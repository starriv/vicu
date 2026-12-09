import Foundation

/// Call or put, independent of any broker's vocabulary.
enum OptionRight: String, Sendable, Hashable {
    case call
    case put
}

/// The option structures the app recognises among open option positions.
enum OptionStrategyKind: String, Sendable, Hashable, CaseIterable {
    case longCall
    case longPut
    case shortCall
    case shortPut
    case bullCallSpread
    case bearPutSpread
    case bullPutSpread
    case bearCallSpread
    case calendarSpread
    case diagonalSpread
    case longStraddle
    case shortStraddle
    case longStrangle
    case shortStrangle
    case butterfly
    case condor
    case ironButterfly
    case ironCondor
    case reverseIronButterfly
    case reverseIronCondor
    /// Shares with a short call written against them.
    case coveredCall
    /// Shares with a long put under them.
    case protectivePut
    /// Shares with a long put under them and a short call over them.
    case collar

    var isSingleLeg: Bool {
        switch self {
        case .longCall, .longPut, .shortCall, .shortPut:
            true
        default:
            false
        }
    }
}

/// One open option position as any broker reports it: an OCC contract, a signed quantity and
/// per-share prices. This is the only input the strategy matcher needs.
struct OptionStrategyLegInput: Sendable, Hashable {
    let symbol: String
    let underlying: String
    let right: OptionRight
    let strike: Decimal
    /// `yyyymmdd`, so that later expirations compare greater.
    let expiration: Int
    /// Contracts held: positive when long, negative when short.
    let quantity: Decimal
    /// Average cost per share, when the broker reports it.
    let averageCost: Decimal?
    /// Current price per share, when the position could be priced.
    let price: Decimal?
    /// Shares per contract.
    let multiplier: Decimal

    init(
        symbol: String,
        underlying: String,
        right: OptionRight,
        strike: Decimal,
        expiration: Int,
        quantity: Decimal,
        averageCost: Decimal?,
        price: Decimal?,
        multiplier: Decimal = 100
    ) {
        self.symbol = symbol
        self.underlying = underlying
        self.right = right
        self.strike = strike
        self.expiration = expiration
        self.quantity = quantity
        self.averageCost = averageCost
        self.price = price
        self.multiplier = multiplier
    }

    /// Builds a leg from an OCC contract symbol (`AAPL270115C00200000`). Returns `nil` when the
    /// symbol is not a well-formed OCC symbol.
    init?(
        occSymbol: String,
        quantity: Decimal,
        averageCost: Decimal?,
        price: Decimal?,
        multiplier: Decimal = 100
    ) {
        guard let contract = OCCOptionSymbol(occSymbol) else {
            return nil
        }

        self.init(
            symbol: contract.symbol,
            underlying: contract.underlying,
            right: contract.right,
            strike: contract.strike,
            expiration: contract.expiration,
            quantity: quantity,
            averageCost: averageCost,
            price: price,
            multiplier: multiplier
        )
    }
}

/// A long share position that option legs may be written against.
struct OptionStrategyStockInput: Sendable, Hashable {
    let underlying: String
    /// Shares held, above zero.
    let quantity: Decimal
    /// Average cost per share, when the broker reports it.
    let averageCost: Decimal?
    /// Current price per share, when the position could be priced.
    let price: Decimal?
}

/// The shares that belong to a strategy: whole lots of the position, never more than it holds.
struct OptionStrategyStockLeg: Sendable, Hashable {
    let input: OptionStrategyStockInput
    /// Shares allotted to the strategy.
    let shares: Decimal

    var cost: Decimal? {
        input.averageCost.map { shares * $0 }
    }

    var marketValue: Decimal? {
        input.price.map { shares * $0 }
    }

    var unrealizedProfitLoss: Decimal? {
        guard let cost, let marketValue else {
            return nil
        }
        return marketValue - cost
    }
}

/// The parts of an OCC option symbol: root, `yymmdd`, `C`/`P`, strike in thousandths.
struct OCCOptionSymbol: Sendable, Hashable {
    let symbol: String
    let underlying: String
    let right: OptionRight
    let strike: Decimal
    let expiration: Int

    init?(_ rawSymbol: String) {
        let normalized = rawSymbol
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "")
        guard normalized.count > 15 else {
            return nil
        }

        let suffix = normalized.suffix(15)
        let root = normalized.dropLast(15)
        let dateText = suffix.prefix(6)
        let rightText = suffix.dropFirst(6).prefix(1)
        let strikeText = suffix.suffix(8)

        guard dateText.allSatisfy({ $0.isASCII && $0.isNumber }), strikeText.allSatisfy({ $0.isASCII && $0.isNumber }),
              let yy = Int(dateText.prefix(2)),
              let month = Int(dateText.dropFirst(2).prefix(2)), (1...12).contains(month),
              let day = Int(dateText.suffix(2)), (1...31).contains(day),
              let strikeThousandths = Int(strikeText), strikeThousandths > 0 else {
            return nil
        }

        let fullYear = 2000 + yy
        guard Self.isValidGregorianDate(year: fullYear, month: month, day: day) else {
            return nil
        }

        switch rightText {
        case "C":
            right = .call
        case "P":
            right = .put
        default:
            return nil
        }

        symbol = normalized
        underlying = String(root)
        strike = Decimal(strikeThousandths) / 1000
        expiration = fullYear * 10_000 + month * 100 + day
    }

    private static func isValidGregorianDate(year: Int, month: Int, day: Int) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone(abbreviation: "UTC")!
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components) else {
            return false
        }
        return calendar.component(.year, from: date) == year
            && calendar.component(.month, from: date) == month
            && calendar.component(.day, from: date) == day
    }

    /// Underlying ticker for a position: OCC root for options, trimmed uppercase ticker otherwise.
    static func underlyingSymbol(for rawSymbol: String, isOption: Bool) -> String {
        let normalized = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard isOption else {
            return normalized
        }
        return OCCOptionSymbol(normalized)?.underlying ?? normalized
    }

    /// Strips trailing adjustment digits from an OCC root (e.g. `AAPL1` -> `AAPL`) for quotes/logos.
    static func baseUnderlying(from root: String) -> String {
        let normalized = root.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let stripped = String(normalized.reversed().drop { $0.isASCII && $0.isNumber }.reversed())
        return stripped.isEmpty ? normalized : stripped
    }
}

/// One contract inside a recognised strategy, with the quantity allotted to that strategy.
struct OptionStrategyLeg: Sendable, Hashable, Identifiable {
    let input: OptionStrategyLegInput
    /// Contracts of this leg that belong to the strategy, signed like `input.quantity`.
    let quantity: Decimal

    var id: String { input.symbol }
    var isLong: Bool { quantity > 0 }

    /// What the allotted contracts cost to open: positive when paid, negative when received.
    var cost: Decimal? {
        input.averageCost.map { quantity * $0 * input.multiplier }
    }

    /// What the allotted contracts are worth now, signed like `quantity`.
    var marketValue: Decimal? {
        input.price.map { quantity * $0 * input.multiplier }
    }

    var unrealizedProfitLoss: Decimal? {
        guard let cost, let marketValue else {
            return nil
        }
        return marketValue - cost
    }
}

/// A set of option positions on one underlying that together form one strategy.
struct OptionStrategyGroup: Sendable, Hashable, Identifiable {
    let kind: OptionStrategyKind
    let underlying: String
    /// Ordered by expiration, then strike, then puts before calls.
    let legs: [OptionStrategyLeg]
    /// How many times the strategy is held.
    let units: Int
    /// The shares in the strategy, for the kinds that include them.
    var stock: OptionStrategyStockLeg?

    var id: String {
        "\(underlying)|\(kind.rawValue)|\(legs.map(\.id).joined(separator: ","))"
    }

    /// Distinct expirations, nearest first.
    var expirations: [Int] {
        Array(Set(legs.map(\.input.expiration))).sorted()
    }

    var hasSingleExpiration: Bool {
        expirations.count == 1
    }

    /// Net amount paid to open the position, shares included: positive for a debit, negative for
    /// a credit. `nil` when any part has no reported cost.
    var netCost: Decimal? {
        Self.sum(legs.map(\.cost) + (stock.map { [$0.cost] } ?? []))
    }

    /// What closing every part now would pay out: positive when it returns cash.
    var marketValue: Decimal? {
        Self.sum(legs.map(\.marketValue) + (stock.map { [$0.marketValue] } ?? []))
    }

    var unrealizedProfitLoss: Decimal? {
        guard let netCost, let marketValue else {
            return nil
        }
        return marketValue - netCost
    }

    /// Unrealized profit or loss as a fraction of the premium at stake.
    var unrealizedProfitLossRatio: Decimal? {
        guard let unrealizedProfitLoss, let netCost, netCost != 0 else {
            return nil
        }
        return unrealizedProfitLoss / abs(netCost)
    }

    private static func sum(_ values: [Decimal?]) -> Decimal? {
        var total = Decimal.zero
        for value in values {
            guard let value else {
                return nil
            }
            total += value
        }
        return total
    }
}

/// Groups flat option positions into strategies. A pure function of the positions: it keeps no
/// state and reads nothing broker-specific, so it gives the same answer for every broker.
///
/// It is conservative. Legs join a strategy only in whole contracts and only in the exact ratio
/// the strategy needs; whatever is left over stays a single leg rather than being forced into a
/// combination.
enum OptionStrategyMatcher {
    /// - Parameter stocks: long share positions on the same underlyings. Option legs that no
    ///   option covers are paired with them, a hundred shares to the contract.
    static func groups(
        for inputs: [OptionStrategyLegInput],
        stocks: [OptionStrategyStockInput] = []
    ) -> [OptionStrategyGroup] {
        let aggregatedInputs = aggregateLegs(inputs)
        let byUnderlying = Dictionary(grouping: aggregatedInputs, by: \.underlying)
        let stockByUnderlying = aggregateStocks(stocks)
        return byUnderlying.keys.sorted().flatMap { underlying in
            groups(
                underlying: underlying,
                inputs: byUnderlying[underlying] ?? [],
                stock: stockByUnderlying[underlying]
            )
        }
    }

    private struct LegAggregationKey: Hashable {
        let symbol: String
        let multiplier: Decimal
    }

    private static func aggregateLegs(_ inputs: [OptionStrategyLegInput]) -> [OptionStrategyLegInput] {
        let valid = inputs.filter {
            !$0.quantity.isNaN && $0.quantity != 0 && !$0.multiplier.isNaN && $0.multiplier > 0
        }
        let grouped = Dictionary(grouping: valid) {
            LegAggregationKey(symbol: $0.symbol, multiplier: $0.multiplier)
        }
        return grouped.keys.sorted { ($0.symbol, $0.multiplier) < ($1.symbol, $1.multiplier) }.compactMap { key in
            guard let items = grouped[key], let first = items.first else {
                return nil
            }
            if items.count == 1 {
                return first
            }

            let totalQuantity = items.reduce(Decimal.zero) { $0 + $1.quantity }
            guard totalQuantity != 0 else {
                return nil
            }

            let totalWeight = items.reduce(Decimal.zero) { $0 + abs($1.quantity) }
            let allSameSign = items.allSatisfy { ($0.quantity > 0) == (first.quantity > 0) }
            let averageCost: Decimal? = {
                guard allSameSign, totalWeight > 0 else {
                    return nil
                }
                var weightedSum = Decimal.zero
                for item in items {
                    guard let cost = item.averageCost, !cost.isNaN else {
                        return nil
                    }
                    weightedSum += abs(item.quantity) * cost
                }
                return weightedSum / totalWeight
            }()

            let price: Decimal? = {
                guard totalWeight > 0 else {
                    return nil
                }
                var weightedSum = Decimal.zero
                for item in items {
                    guard let p = item.price, !p.isNaN else {
                        return nil
                    }
                    weightedSum += abs(item.quantity) * p
                }
                return weightedSum / totalWeight
            }()

            return OptionStrategyLegInput(
                symbol: first.symbol,
                underlying: first.underlying,
                right: first.right,
                strike: first.strike,
                expiration: first.expiration,
                quantity: totalQuantity,
                averageCost: averageCost,
                price: price,
                multiplier: first.multiplier
            )
        }
    }

    private static func aggregateStocks(_ stocks: [OptionStrategyStockInput]) -> [String: OptionStrategyStockInput] {
        let valid = stocks.filter { !$0.quantity.isNaN && $0.quantity > 0 }
        let grouped = Dictionary(grouping: valid) {
            $0.underlying.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        var result: [String: OptionStrategyStockInput] = [:]
        for (underlying, items) in grouped {
            guard !underlying.isEmpty else { continue }
            if items.count == 1, let first = items.first {
                result[underlying] = OptionStrategyStockInput(
                    underlying: underlying,
                    quantity: first.quantity,
                    averageCost: first.averageCost.flatMap { $0.isNaN ? nil : $0 },
                    price: first.price.flatMap { $0.isNaN ? nil : $0 }
                )
                continue
            }
            let totalShares = items.reduce(Decimal.zero) { $0 + $1.quantity }
            guard totalShares > 0 else { continue }
            let averageCost: Decimal? = {
                var sum = Decimal.zero
                for item in items {
                    guard let cost = item.averageCost, !cost.isNaN else { return nil }
                    sum += item.quantity * cost
                }
                return sum / totalShares
            }()
            let price: Decimal? = {
                var sum = Decimal.zero
                for item in items {
                    guard let p = item.price, !p.isNaN else { return nil }
                    sum += item.quantity * p
                }
                return sum / totalShares
            }()
            result[underlying] = OptionStrategyStockInput(
                underlying: underlying,
                quantity: totalShares,
                averageCost: averageCost,
                price: price
            )
        }
        return result
    }

    // MARK: - Matching

    private struct Slot {
        let input: OptionStrategyLegInput
        /// Whole contracts not yet assigned to a strategy, signed.
        var remaining: Int

        var isLong: Bool { remaining > 0 }
        var isShort: Bool { remaining < 0 }
        var size: Int { abs(remaining) }
    }

    private static func groups(
        underlying: String,
        inputs: [OptionStrategyLegInput],
        stock: OptionStrategyStockInput?
    ) -> [OptionStrategyGroup] {
        var fractional: [OptionStrategyLegInput] = []
        var slots: [Slot] = []

        for input in inputs.sorted(by: legOrder) where input.quantity != 0 {
            if let whole = wholeContracts(input.quantity) {
                slots.append(Slot(input: input, remaining: whole))
            } else {
                fractional.append(input)
            }
        }

        var result: [OptionStrategyGroup] = []

        typealias Match = (OptionStrategyKind, [(index: Int, ratio: Int)])

        /// Takes as many units of a match as its legs (and `limit`) allow out of the slots.
        func extract(_ match: Match, limit: Int = .max) -> (legs: [OptionStrategyLeg], units: Int)? {
            let (_, parts) = match
            let units = min(parts.map { slots[$0.index].size / $0.ratio }.min() ?? 0, limit)
            guard units > 0 else {
                return nil
            }
            let legs = parts.map { part -> OptionStrategyLeg in
                let sign = slots[part.index].isLong ? 1 : -1
                let taken = sign * units * part.ratio
                slots[part.index].remaining -= taken
                return OptionStrategyLeg(input: slots[part.index].input, quantity: Decimal(taken))
            }
            return (legs, units)
        }

        func run(_ matchers: [([Slot]) -> Match?]) {
            for matcher in matchers {
                while let match = matcher(slots) {
                    guard let (legs, units) = extract(match) else {
                        break
                    }
                    result.append(makeGroup(kind: match.0, underlying: underlying, legs: legs, units: units))
                }
            }
        }

        // Structures whose risk the options themselves define come first.
        run([matchIron, matchCondor, matchButterfly, matchVertical, matchCalendarOrDiagonal])

        // Then shares cover what no option does: a short call, or a long put they are hedged by.
        if let stock {
            var remainingShares = stock.quantity
            for matcher in [matchCollar, matchCoveredCall, matchProtectivePut] {
                while remainingShares > 0, let match = matcher(slots, remainingShares) {
                    guard let legIndex = match.1.first?.index else {
                        break
                    }
                    let multiplier = slots[legIndex].input.multiplier
                    let lotLimit = flooredWholeUnits(remainingShares / multiplier)
                    guard lotLimit > 0, let (legs, units) = extract(match, limit: lotLimit) else {
                        break
                    }
                    remainingShares -= Decimal(units) * multiplier
                    var group = makeGroup(kind: match.0, underlying: underlying, legs: legs, units: units)
                    group.stock = OptionStrategyStockLeg(input: stock, shares: Decimal(units) * multiplier)
                    result.append(group)
                }
            }
        }

        run([matchStraddleOrStrangle])

        for slot in slots where slot.remaining != 0 {
            let leg = OptionStrategyLeg(input: slot.input, quantity: Decimal(slot.remaining))
            result.append(makeGroup(kind: singleKind(for: leg), underlying: underlying, legs: [leg], units: slot.size))
        }

        for input in fractional {
            let leg = OptionStrategyLeg(input: input, quantity: input.quantity)
            result.append(makeGroup(kind: singleKind(for: leg), underlying: underlying, legs: [leg], units: 1))
        }

        return result.sorted { lhs, rhs in
            let lhsKey = (lhs.expirations.first ?? 0, lhs.legs.first?.input.strike ?? 0, lhs.id)
            let rhsKey = (rhs.expirations.first ?? 0, rhs.legs.first?.input.strike ?? 0, rhs.id)
            return lhsKey < rhsKey
        }
    }

    /// Long put wing, short put, short call, long call on one expiration; or the mirror image.
    private static func matchIron(_ slots: [Slot]) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        for reversed in [false, true] {
            // `inner` legs are the ones nearest the money: short for the standard structure.
            let isInner: (Slot) -> Bool = { reversed ? $0.isLong : $0.isShort }
            let isWing: (Slot) -> Bool = { reversed ? $0.isShort : $0.isLong }

            let innerPuts = indices(in: slots) { $0.input.right == .put && isInner($0) }
                .sorted { slots[$0].input.strike > slots[$1].input.strike }

            for innerPut in innerPuts {
                let expiration = slots[innerPut].input.expiration
                let putStrike = slots[innerPut].input.strike
                let multiplier = slots[innerPut].input.multiplier

                let innerCall = indices(in: slots) {
                    $0.input.right == .call && isInner($0) && $0.input.expiration == expiration
                        && $0.input.multiplier == multiplier
                        && $0.input.strike >= putStrike
                }.min { slots[$0].input.strike < slots[$1].input.strike }

                guard let innerCall else {
                    continue
                }
                let callStrike = slots[innerCall].input.strike

                let wingPut = indices(in: slots) {
                    $0.input.right == .put && isWing($0) && $0.input.expiration == expiration
                        && $0.input.multiplier == multiplier
                        && $0.input.strike < putStrike
                }.max { slots[$0].input.strike < slots[$1].input.strike }

                let wingCall = indices(in: slots) {
                    $0.input.right == .call && isWing($0) && $0.input.expiration == expiration
                        && $0.input.multiplier == multiplier
                        && $0.input.strike > callStrike
                }.min { slots[$0].input.strike < slots[$1].input.strike }

                guard let wingPut, let wingCall else {
                    continue
                }

                let isButterfly = putStrike == callStrike
                let kind: OptionStrategyKind = switch (reversed, isButterfly) {
                case (false, true): .ironButterfly
                case (false, false): .ironCondor
                case (true, true): .reverseIronButterfly
                case (true, false): .reverseIronCondor
                }
                return (kind, [(wingPut, 1), (innerPut, 1), (innerCall, 1), (wingCall, 1)])
            }
        }
        return nil
    }

    /// Long, short, short, long across four strikes of one right, with equal wing widths.
    private static func matchCondor(_ slots: [Slot]) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        for (_, series) in seriesGroups(in: slots) {
            let longs = series.filter { slots[$0].isLong }
            let shorts = series.filter { slots[$0].isShort }
            guard longs.count >= 2, shorts.count >= 2 else {
                continue
            }

            var longByStrike: [Decimal: Int] = [:]
            for longIndex in longs where longByStrike[slots[longIndex].input.strike] == nil {
                longByStrike[slots[longIndex].input.strike] = longIndex
            }

            for (lowShortOffset, lowShort) in shorts.enumerated() {
                let lowShortStrike = slots[lowShort].input.strike
                for highShort in shorts.dropFirst(lowShortOffset + 1) {
                    let highShortStrike = slots[highShort].input.strike
                    guard lowShortStrike < highShortStrike else {
                        continue
                    }
                    for lowLong in longs where slots[lowLong].input.strike < lowShortStrike {
                        let width = lowShortStrike - slots[lowLong].input.strike
                        if let highLong = longByStrike[highShortStrike + width] {
                            return (.condor, [(lowLong, 1), (lowShort, 1), (highShort, 1), (highLong, 1)])
                        }
                    }
                }
            }
        }
        return nil
    }

    /// One long, two short, one long across three evenly spaced strikes of one right.
    private static func matchButterfly(_ slots: [Slot]) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        for (_, series) in seriesGroups(in: slots) {
            let longs = series.filter { slots[$0].isLong }
            guard longs.count >= 2 else {
                continue
            }

            var longByStrike: [Decimal: Int] = [:]
            for longIndex in longs where longByStrike[slots[longIndex].input.strike] == nil {
                longByStrike[slots[longIndex].input.strike] = longIndex
            }

            for body in series where slots[body].isShort && slots[body].size >= 2 {
                let bodyStrike = slots[body].input.strike
                for lowLong in longs where slots[lowLong].input.strike < bodyStrike {
                    let width = bodyStrike - slots[lowLong].input.strike
                    if let highLong = longByStrike[bodyStrike + width] {
                        return (.butterfly, [(lowLong, 1), (body, 2), (highLong, 1)])
                    }
                }
            }
        }
        return nil
    }

    /// One long and one short of the same right and expiration. The closest strikes pair first.
    private static func matchVertical(_ slots: [Slot]) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        var best: (long: Int, short: Int, width: Decimal)?

        for (_, series) in seriesGroups(in: slots) {
            for long in series where slots[long].isLong {
                for short in series where slots[short].isShort {
                    let width = abs(slots[long].input.strike - slots[short].input.strike)
                    if width > 0, best == nil || width < best!.width {
                        best = (long, short, width)
                    }
                }
            }
        }

        guard let best else {
            return nil
        }

        let longStrike = slots[best.long].input.strike
        let shortStrike = slots[best.short].input.strike
        let kind: OptionStrategyKind = switch slots[best.long].input.right {
        case .call: longStrike < shortStrike ? .bullCallSpread : .bearCallSpread
        case .put: longStrike > shortStrike ? .bearPutSpread : .bullPutSpread
        }
        return (kind, [(best.long, 1), (best.short, 1)])
    }

    /// A short near-dated contract covered by a long later-dated one of the same right. The
    /// opposite arrangement leaves the short leg uncovered after the long one expires, so it is
    /// not grouped. Covering latest-dated shorts first prevents greedy pairing from stranding a
    /// later short leg uncovered.
    private static func matchCalendarOrDiagonal(_ slots: [Slot]) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        let coverableShorts = slots.indices.filter { short in
            slots[short].isShort && slots.indices.contains { long in
                slots[long].isLong
                    && slots[long].input.right == slots[short].input.right
                    && slots[long].input.multiplier == slots[short].input.multiplier
                    && slots[long].input.expiration > slots[short].input.expiration
            }
        }
        guard let latestShortExpiration = coverableShorts.map({ slots[$0].input.expiration }).max() else {
            return nil
        }

        var best: (long: Int, short: Int, width: Decimal, gapDays: Int)?

        for short in coverableShorts where slots[short].input.expiration == latestShortExpiration {
            let shortJDN = julianDay(from: slots[short].input.expiration)
            for long in slots.indices where slots[long].isLong
                && slots[long].input.right == slots[short].input.right
                && slots[long].input.multiplier == slots[short].input.multiplier
                && slots[long].input.expiration > slots[short].input.expiration {
                let width = abs(slots[long].input.strike - slots[short].input.strike)
                let gapDays = julianDay(from: slots[long].input.expiration) - shortJDN
                if best == nil || (width, gapDays) < (best!.width, best!.gapDays) {
                    best = (long, short, width, gapDays)
                }
            }
        }

        guard let best else {
            return nil
        }
        return (best.width == 0 ? .calendarSpread : .diagonalSpread, [(best.short, 1), (best.long, 1)])
    }

    /// A long put below a short call on one expiration; the shares sit between them.
    private static func matchCollar(_ slots: [Slot], maxMultiplier: Decimal) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        for call in indices(in: slots, where: {
            $0.input.right == .call && $0.isShort && $0.input.multiplier <= maxMultiplier
        }) {
            let multiplier = slots[call].input.multiplier
            let put = indices(in: slots) {
                $0.input.right == .put && $0.isLong
                    && $0.input.expiration == slots[call].input.expiration
                    && $0.input.multiplier == multiplier
                    && $0.input.strike < slots[call].input.strike
            }.max { slots[$0].input.strike < slots[$1].input.strike }

            if let put {
                return (.collar, [(put, 1), (call, 1)])
            }
        }
        return nil
    }

    private static func matchCoveredCall(_ slots: [Slot], maxMultiplier: Decimal) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        indices(in: slots) {
            $0.input.right == .call && $0.isShort && $0.input.multiplier <= maxMultiplier
        }.first.map { (.coveredCall, [($0, 1)]) }
    }

    private static func matchProtectivePut(_ slots: [Slot], maxMultiplier: Decimal) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        indices(in: slots) {
            $0.input.right == .put && $0.isLong && $0.input.multiplier <= maxMultiplier
        }.min {
            let lhs = slots[$0].input
            let rhs = slots[$1].input
            if lhs.expiration != rhs.expiration {
                return lhs.expiration < rhs.expiration
            }
            return lhs.strike > rhs.strike
        }.map { (.protectivePut, [($0, 1)]) }
    }

    /// A put and a call on one expiration, both long or both short.
    private static func matchStraddleOrStrangle(_ slots: [Slot]) -> (OptionStrategyKind, [(index: Int, ratio: Int)])? {
        var best: (put: Int, call: Int, width: Decimal)?

        for put in slots.indices where slots[put].remaining != 0 && slots[put].input.right == .put {
            for call in slots.indices where slots[call].remaining != 0
                && slots[call].input.right == .call
                && slots[call].input.expiration == slots[put].input.expiration
                && slots[call].input.multiplier == slots[put].input.multiplier
                && slots[call].isLong == slots[put].isLong
                && slots[call].input.strike >= slots[put].input.strike {
                let width = slots[call].input.strike - slots[put].input.strike
                if best == nil || width < best!.width {
                    best = (put, call, width)
                }
            }
        }

        guard let best else {
            return nil
        }

        let isLong = slots[best.put].isLong
        let kind: OptionStrategyKind = if best.width == 0 {
            isLong ? .longStraddle : .shortStraddle
        } else {
            isLong ? .longStrangle : .shortStrangle
        }
        return (kind, [(best.put, 1), (best.call, 1)])
    }

    // MARK: - Helpers

    private struct SeriesKey: Hashable, Comparable {
        let expiration: Int
        let right: OptionRight
        let multiplier: Decimal

        static func < (lhs: SeriesKey, rhs: SeriesKey) -> Bool {
            (lhs.expiration, lhs.right.rawValue, lhs.multiplier) < (rhs.expiration, rhs.right.rawValue, rhs.multiplier)
        }
    }

    /// Unassigned legs grouped by expiration, right, and multiplier, each ordered by strike.
    private static func seriesGroups(in slots: [Slot]) -> [(SeriesKey, [Int])] {
        let open = slots.indices.filter { slots[$0].remaining != 0 }
        let grouped = Dictionary(grouping: open) {
            SeriesKey(
                expiration: slots[$0].input.expiration,
                right: slots[$0].input.right,
                multiplier: slots[$0].input.multiplier
            )
        }
        return grouped.keys.sorted().map { key in
            (key, (grouped[key] ?? []).sorted { slots[$0].input.strike < slots[$1].input.strike })
        }
    }

    private static func indices(in slots: [Slot], where predicate: (Slot) -> Bool) -> [Int] {
        slots.indices.filter { slots[$0].remaining != 0 && predicate(slots[$0]) }
    }

    private static func makeGroup(
        kind: OptionStrategyKind,
        underlying: String,
        legs: [OptionStrategyLeg],
        units: Int
    ) -> OptionStrategyGroup {
        OptionStrategyGroup(
            kind: kind,
            underlying: underlying,
            legs: legs.sorted { legOrder($0.input, $1.input) },
            units: units
        )
    }

    private static func singleKind(for leg: OptionStrategyLeg) -> OptionStrategyKind {
        switch (leg.input.right, leg.isLong) {
        case (.call, true): .longCall
        case (.call, false): .shortCall
        case (.put, true): .longPut
        case (.put, false): .shortPut
        }
    }

    private static func legOrder(_ lhs: OptionStrategyLegInput, _ rhs: OptionStrategyLegInput) -> Bool {
        let lhsRight = lhs.right == .put ? 0 : 1
        let rhsRight = rhs.right == .put ? 0 : 1
        if lhs.expiration != rhs.expiration {
            return lhs.expiration < rhs.expiration
        }
        if lhs.strike != rhs.strike {
            return lhs.strike < rhs.strike
        }
        if lhsRight != rhsRight {
            return lhsRight < rhsRight
        }
        return lhs.symbol < rhs.symbol
    }

    private static func wholeContracts(_ quantity: Decimal) -> Int? {
        guard !quantity.isNaN else {
            return nil
        }
        var value = quantity
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        guard rounded == quantity,
              rounded >= Decimal(Int.min),
              rounded <= Decimal(Int.max) else {
            return nil
        }
        return NSDecimalNumber(decimal: rounded).intValue
    }

    private static func flooredWholeUnits(_ value: Decimal) -> Int {
        guard !value.isNaN, value > 0 else {
            return 0
        }
        var quotient = value
        var floored = Decimal()
        NSDecimalRound(&floored, &quotient, 0, .down)
        guard floored > 0 else {
            return 0
        }
        if floored >= Decimal(Int.max) {
            return Int.max
        }
        return NSDecimalNumber(decimal: floored).intValue
    }

    private static func julianDay(from yyyymmdd: Int) -> Int {
        let year = yyyymmdd / 10_000
        let month = (yyyymmdd % 10_000) / 100
        let day = yyyymmdd % 100
        let a = (14 - month) / 12
        let y = year + 4800 - a
        let m = month + 12 * a - 3
        return day + (153 * m + 2) / 5 + 365 * y + y / 4 - y / 100 + y / 400 - 32045
    }
}
