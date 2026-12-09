import SwiftUI

extension OptionStrategyLegInput {
    /// Reads an open option position as the active broker reports it. Returns `nil` for anything
    /// that is not a well-formed OCC contract with a quantity.
    init?(position: AlpacaPosition) {
        guard let magnitude = NumberParser.decimal(from: position.quantity).map({ abs($0) }), magnitude > 0 else {
            return nil
        }

        let isShort: Bool = switch position.side?.lowercased() {
        case "short": true
        case "long": false
        default: (NumberParser.decimal(from: position.quantity) ?? 0) < 0
        }

        self.init(
            occSymbol: position.symbol,
            quantity: isShort ? -magnitude : magnitude,
            averageCost: NumberParser.decimal(from: position.averageEntryPrice),
            price: NumberParser.decimal(from: position.currentPrice).flatMap { $0 >= 0 ? $0 : nil }
        )
    }
}

extension OptionStrategyStockInput {
    /// Reads a long US equity/ETF share position that options may be written against.
    init?(position: AlpacaPosition) {
        guard (position.assetCategory == .stock || position.assetCategory == .etf),
              position.isUSMarketTradable,
              position.side?.lowercased() != "short",
              let quantity = NumberParser.decimal(from: position.quantity), quantity > 0 else {
            return nil
        }

        self.init(
            underlying: position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            quantity: quantity,
            averageCost: NumberParser.decimal(from: position.averageEntryPrice),
            price: NumberParser.decimal(from: position.currentPrice)
        )
    }
}

/// One row of the option positions list: a recognised strategy, or a position shown as it was
/// before strategies existed.
enum OptionPositionListItem: Identifiable {
    /// A whole position that stands alone, or one the matcher could not read.
    case position(AlpacaPosition)
    /// A strategy. `positions` holds the broker positions behind its legs, by contract symbol.
    case strategy(OptionStrategyGroup, positions: [String: AlpacaPosition])

    var id: String {
        switch self {
        case .position(let position):
            "position|\(position.id)"
        case .strategy(let group, _):
            "strategy|\(group.id)"
        }
    }

    /// - Parameter stocks: the account's share positions, which covered calls, protective puts
    ///   and collars draw on. They are not listed here; they stay in their own category.
    static func items(
        for positions: [AlpacaPosition],
        stocks: [AlpacaPosition] = [],
        precomputedGroups: [OptionStrategyGroup]? = nil
    ) -> [OptionPositionListItem] {
        var bySymbol: [String: AlpacaPosition] = [:]
        var positionsBySymbol: [String: [AlpacaPosition]] = [:]
        var inputs: [OptionStrategyLegInput] = []
        var unreadable: [AlpacaPosition] = []

        for position in positions {
            if let input = OptionStrategyLegInput(position: position) {
                if bySymbol[input.symbol] == nil {
                    bySymbol[input.symbol] = position
                }
                positionsBySymbol[input.symbol, default: []].append(position)
                inputs.append(input)
            } else {
                unreadable.append(position)
            }
        }

        let groups = precomputedGroups ?? OptionStrategyMatcher.groups(
            for: inputs,
            stocks: stocks.compactMap { OptionStrategyStockInput(position: $0) }
        )
        let grouped = groups.map { group -> OptionPositionListItem in
            if group.kind.isSingleLeg,
               let leg = group.legs.first,
               positionsBySymbol[leg.input.symbol]?.count == 1,
               leg.quantity == leg.input.quantity,
               let position = bySymbol[leg.input.symbol] {
                return .position(position)
            }
            return .strategy(group, positions: bySymbol)
        }

        return grouped + unreadable.map { .position($0) }
    }

    /// The strategies formed by option positions, including lone contracts.
    static func strategies(for positions: [AlpacaPosition], stocks: [AlpacaPosition] = []) -> [OptionStrategyGroup] {
        let inputs = positions.compactMap { OptionStrategyLegInput(position: $0) }
        return OptionStrategyMatcher.groups(
            for: inputs,
            stocks: stocks.compactMap { OptionStrategyStockInput(position: $0) }
        )
    }

    /// Finds a strategy again in fresh positions, so a detail screen follows live updates.
    static func strategy(id: String, in positions: [AlpacaPosition]) -> OptionStrategyGroup? {
        let targetUnderlying = id.split(separator: "|", maxSplits: 1).first.map(String.init)
        let scopedPositions: [AlpacaPosition] = if let targetUnderlying, !targetUnderlying.isEmpty {
            positions.filter {
                OCCOptionSymbol.underlyingSymbol(for: $0.symbol, isOption: $0.assetCategory == .option) == targetUnderlying
            }
        } else {
            positions
        }
        let options = scopedPositions.filter { $0.assetCategory == .option }
        let stocks = scopedPositions.filter { $0.assetCategory != .option }
        for item in items(for: options, stocks: stocks) {
            if case .strategy(let group, _) = item, group.id == id {
                return group
            }
        }
        return nil
    }
}

/// Display text and derived figures for a strategy.
enum OptionStrategyDisplay {
    static func title(_ group: OptionStrategyGroup, locale: Locale) -> String {
        "\(group.underlying) \(L10n.OptionStrategy.kind(group.kind, locale: locale))"
    }

    /// "Put 190", with the expiration optionally appended on single-line labels.
    static func contractText(_ leg: OptionStrategyLeg, showsExpiration: Bool) -> String {
        let right = leg.input.right == .call ? "Call" : "Put"
        let strike = NSDecimalNumber(decimal: leg.input.strike).stringValue
        guard showsExpiration else {
            return "\(right) \(strike)"
        }
        return "\(right) \(strike) · \(shortExpiration(leg.input.expiration))"
    }

    static func optionPrice(_ value: Decimal?) -> String {
        guard let value, !value.isNaN, value >= 0 else {
            return AppFormatter.placeholder
        }
        let fractionLength = value >= 10 ? 2 : 3
        return AppFormatter.money(value, fractionLength: fractionLength)
    }

    static func sideText(_ leg: OptionStrategyLeg, locale: Locale) -> String {
        leg.isLong ? L10n.OptionStrategy.buyShort(locale: locale) : L10n.OptionStrategy.sellShort(locale: locale)
    }

    static func sideTint(_ leg: OptionStrategyLeg) -> Color {
        leg.isLong ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    static func signedShares(_ stock: OptionStrategyStockLeg) -> String {
        "+\(NSDecimalNumber(decimal: stock.shares).stringValue)"
    }

    static func signedQuantity(_ leg: OptionStrategyLeg) -> String {
        let text = NSDecimalNumber(decimal: abs(leg.quantity)).stringValue
        return leg.isLong ? "+\(text)" : "-\(text)"
    }

    /// "Jan 15, 2027 · 37d · 2×" for one expiration, "12/18 – 1/15 · 1×" for several.
    /// `compact` drops the year, for rows that share their width with a logo and a total.
    static func summaryText(
        _ group: OptionStrategyGroup,
        locale: Locale,
        compact: Bool = false,
        now: Date = Date()
    ) -> String {
        var parts: [String] = []
        let expirations = group.expirations

        if expirations.count == 1, let expiration = expirations.first {
            let date = compact ? monthDayExpiration(expiration, locale: locale) : longExpiration(expiration, locale: locale)
            parts.append(L10n.OptionStrategy.expires(date, locale: locale))
            if let days = daysToExpiration(expiration, now: now) {
                parts.append(L10n.OptionStrategy.days(days, locale: locale))
            }
        } else if let first = expirations.first, let last = expirations.last {
            parts.append("\(shortExpiration(first)) – \(shortExpiration(last))")
        }

        if !group.kind.isSingleLeg {
            parts.append(L10n.OptionStrategy.units(group.units, locale: locale))
        }
        return parts.joined(separator: " · ")
    }

    static func netPremiumTitle(_ group: OptionStrategyGroup, locale: Locale) -> String {
        // With shares in it (or when cost is unknown) the figure is net cost, not a premium direction.
        if group.stock != nil || group.netCost == nil {
            return L10n.OptionStrategy.netCost(locale: locale)
        }
        return (group.netCost ?? 0) < 0
            ? L10n.OptionStrategy.netCredit(locale: locale)
            : L10n.OptionStrategy.netDebit(locale: locale)
    }

    static func netPremiumText(_ group: OptionStrategyGroup) -> String {
        guard let netCost = group.netCost else {
            return AppFormatter.placeholder
        }
        return AppFormatter.money(abs(netCost))
    }

    static func signedMoney(_ value: Decimal?) -> String {
        guard let value, !value.isNaN else {
            return AppFormatter.placeholder
        }
        if abs(value) < Decimal(string: "0.005")! {
            return AppFormatter.money(Decimal.zero)
        }
        return value > 0 ? "+\(AppFormatter.money(value))" : AppFormatter.money(value)
    }

    static func tint(for value: Decimal?) -> Color {
        guard let value, !value.isNaN else {
            return .secondary
        }
        return value >= 0 ? AppTheme.ColorToken.positive : AppTheme.ColorToken.negative
    }

    static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }

    /// The expiration payoff of the strategy, when it has one: every leg must expire together
    /// and carry a cost. Calendars and diagonals have no exact expiration payoff.
    static func payoffSpec(_ group: OptionStrategyGroup, underlyingPrice: Double?) -> OptionPayoffSpec? {
        guard group.hasSingleExpiration, group.units > 0, !group.legs.isEmpty else {
            return nil
        }
        let firstMultiplier = group.legs[0].input.multiplier
        guard !firstMultiplier.isNaN, firstMultiplier > 0,
              group.legs.allSatisfy({ $0.input.multiplier == firstMultiplier }) else {
            return nil
        }

        var legs: [OptionPayoffLeg] = []
        for leg in group.legs {
            guard let averageCost = leg.input.averageCost, !averageCost.isNaN else {
                return nil
            }
            let absQuantity = abs(leg.quantity)
            var copy = absQuantity
            var rounded = Decimal()
            NSDecimalRound(&rounded, &copy, 0, .plain)
            guard rounded == absQuantity,
                  rounded > 0,
                  rounded <= Decimal(Int.max) else {
                return nil
            }
            let contracts = NSDecimalNumber(decimal: rounded).intValue
            guard contracts > 0, contracts % group.units == 0 else {
                return nil
            }
            legs.append(
                OptionPayoffLeg(
                    right: leg.input.right,
                    side: leg.isLong ? .long : .short,
                    strike: leg.input.strike,
                    premium: averageCost,
                    ratio: contracts / group.units
                )
            )
        }

        var stock: OptionPayoffStock?
        if let stockLeg = group.stock {
            guard let averageCost = stockLeg.input.averageCost, !averageCost.isNaN else {
                return nil
            }
            stock = OptionPayoffStock(
                costBasis: averageCost,
                ratio: stockLeg.shares / (Decimal(group.units) * firstMultiplier)
            )
        }

        let underlyingDecimal = underlyingPrice.flatMap { value -> Decimal? in
            guard value.isFinite, value > 0 else { return nil }
            return Decimal(string: String(value)) ?? Decimal(value)
        }
        let spec = OptionPayoffSpec(
            legs: legs,
            stock: stock,
            contracts: group.units,
            multiplier: firstMultiplier,
            underlyingPrice: underlyingDecimal
        )
        return spec.isValid ? spec : nil
    }

    static func boundText(_ bound: OptionPayoffBoundDecimal?, locale: Locale) -> String {
        switch bound {
        case .none:
            AppFormatter.placeholder
        case .unlimited:
            L10n.Trade.optionPayoffUnlimited(locale: locale)
        case .finite(let value):
            if abs(value) < Decimal(string: "0.005")! {
                AppFormatter.money(Decimal.zero)
            } else {
                (value > 0 ? "+" : "") + AppFormatter.compactMoney(value, threshold: 100_000)
            }
        }
    }

    static func boundTint(_ bound: OptionPayoffBoundDecimal?, isMaxProfit: Bool) -> Color {
        guard case .finite(let value) = bound else {
            return .primary
        }
        if isMaxProfit && value < 0 {
            return AppTheme.ColorToken.negative
        }
        if !isMaxProfit && value > 0 {
            return AppTheme.ColorToken.positive
        }
        return .primary
    }

    // MARK: - Expirations

    private static func components(_ expiration: Int) -> (year: Int, month: Int, day: Int) {
        (expiration / 10_000, (expiration % 10_000) / 100, expiration % 100)
    }

    static func longExpiration(_ expiration: Int, locale: Locale = AppLocale.current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = components(expiration)
        guard let date = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) else {
            return shortExpiration(expiration)
        }
        var style = Date.FormatStyle.dateTime.year().month(.abbreviated).day().locale(locale)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    /// "Jan 15" / "1月15日".
    static func monthDayExpiration(_ expiration: Int, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = components(expiration)
        guard let date = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) else {
            return shortExpiration(expiration)
        }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(locale)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func shortExpiration(_ expiration: Int) -> String {
        let parts = components(expiration)
        return "\(parts.month)/\(parts.day)"
    }

    static func daysToExpiration(_ expiration: Int, now: Date = Date()) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let parts = components(expiration)
        guard let date = calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)),
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day else {
            return nil
        }
        return max(0, days)
    }
}

/// A strategy in the positions list: what it is, what it has made, and its legs.
struct OptionStrategyCard: View {
    let group: OptionStrategyGroup
    let locale: Locale

    private var showsLegExpiration: Bool {
        !group.hasSingleExpiration
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Divider()
                .opacity(0.36)

            VStack(spacing: 0) {
                if let stock = group.stock {
                    stockRow(stock)
                }
                ForEach(group.legs) { leg in
                    legRow(leg)
                }
            }

            if !group.kind.isSingleLeg {
                Divider()
                    .opacity(0.36)

                footer
            }
        }
        .padding(16)
        .background(
            AppTheme.ColorToken.groupedSurface,
            in: RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.CornerRadius.groupedSurface, style: .continuous))
    }

    private var sideMinWidth: CGFloat {
        locale.language.languageCode?.identifier == "zh" ? 22 : 34
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            // The underlying's company logo when logos are on, its generated badge otherwise.
            SymbolLogoView(symbol: OCCOptionSymbol.baseUnderlying(from: group.underlying), size: 38, assetCategory: .stock)

            // Two rows rather than two columns: the name competes for width only with the
            // total, and the summary only with the percentage.
            VStack(spacing: 7) {
                HStack(alignment: .center, spacing: 8) {
                    Text(group.underlying)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()

                    Text(L10n.OptionStrategy.kind(group.kind, locale: locale))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill), in: Capsule())

                    Spacer(minLength: 4)

                    Text(OptionStrategyDisplay.signedMoney(group.unrealizedProfitLoss))
                        .font(.headline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(OptionStrategyDisplay.tint(for: group.unrealizedProfitLoss))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .layoutPriority(1)
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(OptionStrategyDisplay.summaryText(group, locale: locale, compact: true))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 4)

                    Text(AppFormatter.signedPercent(group.unrealizedProfitLossRatio.map(OptionStrategyDisplay.double)))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(OptionStrategyDisplay.tint(for: group.unrealizedProfitLoss))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    private func legRow(_ leg: OptionStrategyLeg) -> some View {
        row(
            side: OptionStrategyDisplay.sideText(leg, locale: locale),
            sideTint: OptionStrategyDisplay.sideTint(leg),
            name: OptionStrategyDisplay.contractText(leg, showsExpiration: false),
            expiration: showsLegExpiration ? OptionStrategyDisplay.shortExpiration(leg.input.expiration) : nil,
            quantity: OptionStrategyDisplay.signedQuantity(leg),
            price: OptionStrategyDisplay.optionPrice(leg.input.price),
            profitLoss: leg.unrealizedProfitLoss
        )
    }

    private func stockRow(_ stock: OptionStrategyStockLeg) -> some View {
        row(
            side: L10n.OptionStrategy.holdShort(locale: locale),
            sideTint: .secondary,
            name: L10n.OptionStrategy.shares(locale: locale),
            expiration: nil,
            quantity: OptionStrategyDisplay.signedShares(stock),
            price: AppFormatter.money(stock.input.price),
            profitLoss: stock.unrealizedProfitLoss
        )
    }

    private func row(
        side: String,
        sideTint: Color,
        name: String,
        expiration: String?,
        quantity: String,
        price: String,
        profitLoss: Decimal?
    ) -> some View {
        HStack(spacing: 6) {
            Text(side)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(sideTint)
                .lineLimit(1)
                .frame(minWidth: sideMinWidth, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if let expiration {
                    Text(expiration)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(quantity)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(minWidth: 28, alignment: .trailing)

            Text(price)
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(minWidth: 52, alignment: .trailing)

            Text(OptionStrategyDisplay.signedMoney(profitLoss))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(OptionStrategyDisplay.tint(for: profitLoss))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(minWidth: 68, alignment: .trailing)
        }
        // A leg that carries its expiration on a second line needs air between rows.
        .padding(.vertical, expiration == nil ? 0 : 5)
        .frame(minHeight: 36)
    }

    private var footer: some View {
        let metrics = OptionStrategyDisplay.payoffSpec(group, underlyingPrice: nil)
            .map(OptionPayoffEngine.computeMetrics(for:))

        return HStack(alignment: .top, spacing: 12) {
            metric(
                title: OptionStrategyDisplay.netPremiumTitle(group, locale: locale),
                value: OptionStrategyDisplay.netPremiumText(group)
            )
            if let metrics {
                metric(
                    title: L10n.Trade.optionPayoffMaxProfit(locale: locale),
                    value: OptionStrategyDisplay.boundText(metrics.maxProfitDecimal, locale: locale),
                    valueTint: OptionStrategyDisplay.boundTint(metrics.maxProfitDecimal, isMaxProfit: true)
                )
                metric(
                    title: L10n.Trade.optionPayoffMaxLoss(locale: locale),
                    value: OptionStrategyDisplay.boundText(metrics.maxLossDecimal, locale: locale),
                    valueTint: OptionStrategyDisplay.boundTint(metrics.maxLossDecimal, isMaxProfit: false)
                )
            } else {
                // Without one shared expiration there is no exact bound to state.
                metric(
                    title: L10n.string("position_detail.market_value", locale: locale),
                    value: AppFormatter.money(group.marketValue)
                )
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
    }

    private func metric(title: String, value: String, valueTint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(value)
                .font(.footnote.monospacedDigit().weight(.semibold))
                .foregroundStyle(valueTint)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The option positions list, one card per strategy.
struct OptionStrategyPositionList: View {
    let positions: [AlpacaPosition]
    /// The account's share positions, for the strategies that include shares.
    var stocks: [AlpacaPosition] = []
    var precomputedGroups: [OptionStrategyGroup]? = nil
    let locale: Locale

    var body: some View {
        LazyVStack(spacing: 12) {
            ForEach(OptionPositionListItem.items(for: positions, stocks: stocks, precomputedGroups: precomputedGroups)) { item in
                switch item {
                case .position(let position):
                    NavigationLink {
                        PositionDetailView(position: position)
                    } label: {
                        PositionListCard(position: position, locale: locale)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(position.listAccessibilityTitle(locale: locale))

                case .strategy(let group, let positions):
                    NavigationLink {
                        if group.kind.isSingleLeg, let position = group.legs.first.flatMap({ positions[$0.input.symbol] }) {
                            PositionDetailView(position: position)
                        } else {
                            OptionStrategyDetailView(group: group)
                        }
                    } label: {
                        OptionStrategyCard(group: group, locale: locale)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
