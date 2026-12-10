import Foundation

private extension OptionStrategyLegInput {
    var inverted: OptionStrategyLegInput {
        OptionStrategyLegInput(
            symbol: symbol,
            underlying: underlying,
            right: right,
            strike: strike,
            expiration: expiration,
            quantity: -quantity,
            averageCost: averageCost,
            price: price,
            multiplier: multiplier
        )
    }
}

private extension OptionStrategyStockLeg {
    var inverted: OptionStrategyStockLeg {
        OptionStrategyStockLeg(
            input: OptionStrategyStockInput(
                underlying: input.underlying,
                quantity: -input.quantity,
                averageCost: input.averageCost,
                price: input.price
            ),
            shares: -shares
        )
    }
}

extension AlpacaOrder {
    var isMultiLegOptionOrder: Bool {
        orderClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "mleg"
    }
}

struct OrderOptionStrategy: Equatable, Sendable {
    struct NetPrice: Equatable, Sendable {
        let amount: Decimal
        let isCredit: Bool
    }

    struct ParsedLegs: Sendable {
        let inputs: [OptionStrategyLegInput]
        let stock: OptionStrategyStockLeg?
        let combinations: Decimal?
        let filledCombinations: Decimal?
        let legIntentCloses: Bool?
        let rawLegs: [AlpacaOrder]
        let totalBySymbol: [String: Decimal]
        let remainingBySymbol: [String: Decimal]
    }

    let underlying: String
    let tradedKind: OptionStrategyKind?
    let closedKind: OptionStrategyKind?
    let legIntentCloses: Bool?
    private(set) var closesPosition: Bool
    let legs: [OptionStrategyLeg]
    let stock: OptionStrategyStockLeg?
    let combinations: Decimal?
    let filledCombinations: Decimal?
    let filledNetPrice: NetPrice?
    let limitNetPrice: NetPrice?
    private let fallbackIsCredit: Bool

    var displayNetPrice: NetPrice? {
        filledNetPrice ?? limitNetPrice
    }

    var netPrice: Decimal? {
        displayNetPrice?.amount
    }

    var isCredit: Bool {
        displayNetPrice?.isCredit ?? fallbackIsCredit
    }

    var expirations: [Int] {
        Array(Set(legs.map(\.input.expiration))).sorted()
    }

    var hasSingleExpiration: Bool {
        expirations.count == 1
    }

    var kind: OptionStrategyKind? {
        closesPosition ? closedKind : tradedKind
    }

    func closing(_ closesPosition: Bool) -> OrderOptionStrategy {
        var copy = self
        copy.closesPosition = legIntentCloses ?? closesPosition
        return copy
    }

    var supportsPayoffChart: Bool {
        payoffSpec(underlyingPrice: nil) != nil
    }

    func isExpired(now: Date = Date()) -> Bool {
        guard let latestExpiration = expirations.max() else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.easternTimeZone
        let components = calendar.dateComponents([.year, .month, .day], from: now)
        guard let year = components.year,
              let month = components.month,
              let day = components.day else {
            return false
        }
        let today = year * 10_000 + month * 100 + day
        return latestExpiration < today
    }

    static func underlyingSymbol(of order: AlpacaOrder) -> String? {
        guard order.isMultiLegOptionOrder else {
            return nil
        }
        let symbol = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !symbol.isEmpty, OCCOptionSymbol(symbol) == nil {
            return symbol
        }
        for leg in order.legs ?? [] {
            if let contract = OCCOptionSymbol(leg.symbol) {
                return OCCOptionSymbol.baseUnderlying(from: contract.underlying)
            }
        }
        return nil
    }

    static func parseLegs(of order: AlpacaOrder) -> ParsedLegs? {
        guard order.isMultiLegOptionOrder, let rawLegs = order.legs, !rawLegs.isEmpty else {
            return nil
        }

        let combinations = positive(order.quantity) ?? positive(order.filledQuantity)
        let filledCombinations = positive(order.filledQuantity)
        var inputs: [OptionStrategyLegInput] = []
        var stockSharesBySymbol: [String: Decimal] = [:]
        var totalBySymbol: [String: Decimal] = [:]
        var remainingBySymbol: [String: Decimal] = [:]

        for leg in rawLegs {
            guard let size = legOrderQuantity(
                leg,
                combinations: combinations,
                filledCombinations: filledCombinations
            ),
                  let isLong = isLong(side: leg.side) else {
                return nil
            }
            let signedQuantity = isLong ? size : -size
            let filledSize = legFilledQuantityForRemaining(
                leg,
                totalLegSize: size,
                combinations: combinations,
                filledCombinations: filledCombinations
            )
            let remainingMagnitude = max(.zero, size - filledSize)
            let signedRemaining = isLong ? remainingMagnitude : -remainingMagnitude

            if let input = OptionStrategyLegInput(
                occSymbol: leg.symbol,
                quantity: signedQuantity,
                averageCost: nil,
                price: nil
            ) {
                inputs.append(input)
                totalBySymbol[input.symbol, default: .zero] += signedQuantity
                remainingBySymbol[input.symbol, default: .zero] += signedRemaining
            } else {
                let assetClass = leg.assetClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let symbol = leg.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard assetClass == "us_equity", !symbol.isEmpty else {
                    return nil
                }
                stockSharesBySymbol[symbol, default: .zero] += signedQuantity
                totalBySymbol[symbol, default: .zero] += signedQuantity
                remainingBySymbol[symbol, default: .zero] += signedRemaining
            }
        }

        guard !inputs.isEmpty else {
            return nil
        }

        let stockLeg: OptionStrategyStockLeg?
        if stockSharesBySymbol.isEmpty {
            stockLeg = nil
        } else {
            guard stockSharesBySymbol.count == 1,
                  let (stockSymbol, shares) = stockSharesBySymbol.first,
                  shares != 0 else {
                return nil
            }
            let optionBaseUnderlyings = Set(inputs.map { OCCOptionSymbol.baseUnderlying(from: $0.underlying) })
            guard optionBaseUnderlyings.count == 1, optionBaseUnderlyings.first == stockSymbol else {
                return nil
            }
            let stockInput = OptionStrategyStockInput(
                underlying: stockSymbol,
                quantity: shares,
                averageCost: nil,
                price: nil
            )
            stockLeg = OptionStrategyStockLeg(input: stockInput, shares: shares)
        }

        return ParsedLegs(
            inputs: inputs,
            stock: stockLeg,
            combinations: combinations,
            filledCombinations: filledCombinations,
            legIntentCloses: Self.closingIntent(of: rawLegs),
            rawLegs: rawLegs,
            totalBySymbol: totalBySymbol,
            remainingBySymbol: remainingBySymbol
        )
    }

    static func resolve(_ order: AlpacaOrder, closesPosition: Bool = false) -> OrderOptionStrategy? {
        guard let parsed = parseLegs(of: order) else {
            return nil
        }

        let traded = classify(parsed.inputs, stock: parsed.stock)
        let closed = classify(
            parsed.inputs.map(\.inverted),
            stock: parsed.stock.map { $0.inverted }
        )
        let legs = traded.legs ?? parsed.inputs
            .map { OptionStrategyLeg(input: $0, quantity: $0.quantity) }
            .sorted { OptionStrategyMatcher.legOrder($0.input, $1.input) }

        let filledNetPrice = resolveFilledNetPrice(
            order: order,
            rawLegs: parsed.rawLegs,
            combinations: parsed.combinations,
            filledCombinations: parsed.filledCombinations,
            optionInputs: parsed.inputs
        )
        let limitNetPrice = resolveLimitNetPrice(order: order)

        return OrderOptionStrategy(
            underlying: underlyingSymbol(order: order, inputs: parsed.inputs),
            tradedKind: traded.kind,
            closedKind: closed.kind,
            legIntentCloses: parsed.legIntentCloses,
            closesPosition: parsed.legIntentCloses ?? closesPosition,
            legs: legs,
            stock: parsed.stock,
            combinations: parsed.combinations,
            filledCombinations: parsed.filledCombinations,
            filledNetPrice: filledNetPrice,
            limitNetPrice: limitNetPrice,
            fallbackIsCredit: isSellOrder(order.side)
        )
    }

    func payoffSpec(underlyingPrice: Decimal?) -> OptionPayoffSpec? {
        guard !closesPosition,
              let netPrice,
              netPrice >= 0,
              let units = OptionStrategyMatcher.wholePositiveCount(combinations) else {
            return nil
        }

        let signedNetDebit = isCredit ? -netPrice : netPrice
        if let stock {
            guard stock.shares > 0 else {
                return nil
            }
            return OptionStrategyDisplay.payoffSpec(
                legs: legs,
                units: units,
                premium: { _, _ in .perContract(0) },
                stockShares: stock.shares,
                stockCostBasis: { signedNetDebit / $0 },
                underlyingPrice: underlyingPrice
            )
        }

        let premiumIndex: Int?
        if netPrice == 0 {
            premiumIndex = nil
        } else {
            let matching = legs.indices.filter { legs[$0].isLong != isCredit }
            guard let first = matching.first else {
                return nil
            }
            premiumIndex = matching.first { index in
                OptionStrategyMatcher.wholePositiveCount(abs(legs[index].quantity)) == units
            } ?? first
        }
        return OptionStrategyDisplay.payoffSpec(
            legs: legs,
            units: units,
            premium: { index, _ in .perUnit(index == premiumIndex ? netPrice : 0) },
            stockShares: nil,
            stockCostBasis: { _ in nil },
            underlyingPrice: underlyingPrice
        )
    }

    private static func classify(
        _ inputs: [OptionStrategyLegInput],
        stock: OptionStrategyStockLeg?
    ) -> (kind: OptionStrategyKind?, legs: [OptionStrategyLeg]?) {
        let groups = OptionStrategyMatcher.groups(
            for: inputs,
            stocks: stock.flatMap { $0.shares > 0 ? [$0.input] : nil } ?? []
        )
        guard groups.count == 1, let group = groups.first else {
            return (nil, nil)
        }
        let stockMatches = stock == nil ? group.stock == nil : group.stock?.shares == stock?.shares
        return stockMatches ? (group.kind, group.legs) : (nil, nil)
    }

    private static func closingIntent(of rawLegs: [AlpacaOrder]) -> Bool? {
        let intents = rawLegs.map { $0.positionIntent?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" }
        if intents.allSatisfy({ $0.hasSuffix("_to_close") }) {
            return true
        }
        if intents.allSatisfy({ $0.hasSuffix("_to_open") }) {
            return false
        }
        return nil
    }

    private static func legOrderQuantity(
        _ leg: AlpacaOrder,
        combinations: Decimal?,
        filledCombinations: Decimal?
    ) -> Decimal? {
        if let legQty = positive(leg.quantity) {
            return legQty
        }
        if let legFilled = positive(leg.filledQuantity) {
            if let combinations,
               let filledCombinations,
               filledCombinations > 0,
               filledCombinations < combinations {
                return (legFilled / filledCombinations) * combinations
            }
            return legFilled
        }
        return combinations
    }

    private static func legFilledQuantityForRemaining(
        _ leg: AlpacaOrder,
        totalLegSize: Decimal,
        combinations: Decimal?,
        filledCombinations: Decimal?
    ) -> Decimal {
        if let legFilled = positive(leg.filledQuantity) {
            return legFilled
        }
        let isBlank = leg.filledQuantity?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        if isBlank, let combinations, let filledCombinations, combinations > 0 {
            return (totalLegSize * filledCombinations) / combinations
        }
        return .zero
    }

    private static func resolveFilledNetPrice(
        order: AlpacaOrder,
        rawLegs: [AlpacaOrder],
        combinations: Decimal?,
        filledCombinations: Decimal?,
        optionInputs: [OptionStrategyLegInput]
    ) -> NetPrice? {
        guard let filledCombinations else {
            return nil
        }
        if let avg = NumberParser.decimal(from: order.filledAveragePrice), !avg.isNaN {
            return NetPrice(amount: abs(avg), isCredit: avg < 0 ? true : isSellOrder(order.side))
        }
        if let legNet = netFillPriceFromLegs(
            rawLegs,
            combinations: combinations,
            filledCombinations: filledCombinations,
            optionInputs: optionInputs
        ) {
            return NetPrice(amount: abs(legNet), isCredit: legNet < 0)
        }
        return nil
    }

    private static func resolveLimitNetPrice(order: AlpacaOrder) -> NetPrice? {
        guard let limit = NumberParser.decimal(from: order.limitPrice), !limit.isNaN else {
            return nil
        }
        return NetPrice(amount: abs(limit), isCredit: limit < 0 ? true : isSellOrder(order.side))
    }

    private static func netFillPriceFromLegs(
        _ rawLegs: [AlpacaOrder],
        combinations: Decimal?,
        filledCombinations: Decimal,
        optionInputs: [OptionStrategyLegInput]
    ) -> Decimal? {
        guard filledCombinations > 0 else {
            return nil
        }
        let sharedMultiplier: Decimal? = {
            guard let first = optionInputs.first?.multiplier,
                  !first.isNaN,
                  first > 0,
                  optionInputs.allSatisfy({ $0.multiplier == first }) else {
                return nil
            }
            return first
        }()
        var netCashFlow = Decimal.zero
        for leg in rawLegs {
            guard let fillPrice = NumberParser.decimal(from: leg.filledAveragePrice),
                  !fillPrice.isNaN,
                  fillPrice >= 0,
                  let isLong = isLong(side: leg.side) else {
                return nil
            }
            let qty: Decimal
            if let legFilled = positive(leg.filledQuantity) {
                qty = legFilled
            } else if leg.filledQuantity?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true,
                      let combinations,
                      filledCombinations == combinations,
                      let legQty = positive(leg.quantity) {
                qty = legQty
            } else {
                return nil
            }
            let effectiveQty: Decimal
            if OCCOptionSymbol(leg.symbol) != nil {
                effectiveQty = qty
            } else if let sharedMultiplier {
                effectiveQty = qty / sharedMultiplier
            } else {
                return nil
            }
            netCashFlow += (isLong ? fillPrice : -fillPrice) * effectiveQty
        }
        return netCashFlow / filledCombinations
    }

    private static func underlyingSymbol(order: AlpacaOrder, inputs: [OptionStrategyLegInput]) -> String {
        let symbol = order.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !symbol.isEmpty, OCCOptionSymbol(symbol) == nil {
            return symbol
        }
        return OCCOptionSymbol.baseUnderlying(from: inputs.first?.underlying ?? symbol)
    }

    private static func isLong(side: String?) -> Bool? {
        switch side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "buy": true
        case "sell": false
        default: nil
        }
    }

    private static func isSellOrder(_ side: String?) -> Bool {
        side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "sell"
    }

    private static func positive(_ text: String?) -> Decimal? {
        guard let value = NumberParser.decimal(from: text), !value.isNaN, value > 0 else {
            return nil
        }
        return value
    }

    private static let easternTimeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600) ?? .gmt
}

enum OrderPositionEffect {
    static func closingCombinationIDs(
        in orders: [AlpacaOrder],
        heldContracts: [String: Decimal]
    ) -> Set<String> {
        guard orders.contains(where: \.isMultiLegOptionOrder) else {
            return []
        }

        var closingIDs = Set<String>()
        var events: [Event] = []
        var totalFillsBySymbol: [String: Decimal] = [:]
        var seenFillOrderIDs = Set<String>()

        func appendFillEvent(for order: AlpacaOrder) {
            if !order.id.isEmpty, !seenFillOrderIDs.insert(order.id).inserted {
                return
            }
            let orderFills = fills(of: order)
            guard !orderFills.isEmpty,
                  let rawFilledAt = AlpacaDateParser.date(order.filledAt ?? order.updatedAt ?? order.submittedAt ?? order.createdAt) else {
                return
            }
            let submittedAt = AlpacaDateParser.date(order.submittedAt ?? order.createdAt) ?? rawFilledAt
            let fillDate = max(rawFilledAt, submittedAt)
            events.append(Event(
                date: fillDate,
                orderSubmittedAt: submittedAt,
                isFill: true,
                order: order,
                parsed: nil,
                fills: orderFills
            ))
            for fill in orderFills {
                totalFillsBySymbol[fill.symbol, default: .zero] += fill.quantity
            }
        }

        for order in orders {
            if order.isMultiLegOptionOrder {
                if let parsed = OrderOptionStrategy.parseLegs(of: order) {
                    if let intentCloses = parsed.legIntentCloses {
                        if intentCloses {
                            closingIDs.insert(order.id)
                        }
                    } else if OrderStatusFilter.open.matches(order) {
                        let hasRemaining = parsed.remainingBySymbol.values.contains { $0 != 0 }
                        let targets = hasRemaining
                            ? parsed.remainingBySymbol.filter { $0.value != 0 }
                            : parsed.totalBySymbol
                        if reduces(heldContracts, with: targets) {
                            closingIDs.insert(order.id)
                        }
                    } else if let submitted = AlpacaDateParser.date(order.submittedAt ?? order.createdAt) {
                        events.append(Event(
                            date: submitted,
                            orderSubmittedAt: submitted,
                            isFill: false,
                            order: order,
                            parsed: parsed,
                            fills: []
                        ))
                    }
                }
                appendFillEvent(for: order)
            } else {
                appendFillEvent(for: order)
                if let legs = order.legs, !legs.isEmpty {
                    for leg in flattenedNonMultiLegChildren(legs) {
                        appendFillEvent(for: leg)
                    }
                }
            }
        }

        events.sort { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date < rhs.date
            }
            if lhs.orderSubmittedAt != rhs.orderSubmittedAt {
                return lhs.orderSubmittedAt < rhs.orderSubmittedAt
            }
            if lhs.isFill != rhs.isFill {
                return !lhs.isFill
            }
            return lhs.order.id < rhs.order.id
        }

        var netContracts: [String: Decimal] = [:]
        for (symbol, heldQty) in heldContracts where heldQty != 0 {
            let delta = totalFillsBySymbol[symbol] ?? .zero
            let inferredInitial = heldQty - delta
            if (heldQty > 0 && inferredInitial > 0) || (heldQty < 0 && inferredInitial < 0) {
                netContracts[symbol] = inferredInitial
            }
        }

        for event in events {
            if event.isFill {
                for fill in event.fills {
                    if fill.isExplicitClose {
                        let current = netContracts[fill.symbol] ?? .zero
                        if current != 0 && (current > 0) != (fill.quantity > 0) {
                            let updated = current + fill.quantity
                            if (updated > 0) == (current > 0) {
                                netContracts[fill.symbol] = updated
                            } else {
                                netContracts[fill.symbol] = .zero
                            }
                        }
                    } else {
                        netContracts[fill.symbol, default: .zero] += fill.quantity
                    }
                }
            } else if let parsed = event.parsed {
                if reduces(netContracts, with: parsed.totalBySymbol) {
                    closingIDs.insert(event.order.id)
                }
            }
        }
        return closingIDs
    }

    static func heldContracts(in positions: [Holding]) -> [String: Decimal] {
        var result: [String: Decimal] = [:]
        for position in positions {
            if position.assetCategory == .option {
                if let input = OptionStrategyLegInput(position: position) {
                    result[input.symbol, default: .zero] += input.quantity
                }
            } else if (position.assetCategory == .stock || position.assetCategory == .etf),
                      position.isUSMarketTradable,
                      let magnitude = NumberParser.decimal(from: position.quantity).map({ abs($0) }),
                      magnitude > 0 {
                let symbol = position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard !symbol.isEmpty else { continue }
                let isShort: Bool = switch position.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "short": true
                case "long": false
                default: (NumberParser.decimal(from: position.quantity) ?? 0) < 0
                }
                result[symbol, default: .zero] += isShort ? -magnitude : magnitude
            }
        }
        return result
    }

    private static func flattenedNonMultiLegChildren(_ legs: [AlpacaOrder]) -> [AlpacaOrder] {
        var result: [AlpacaOrder] = []
        for leg in legs where !leg.isMultiLegOptionOrder {
            result.append(leg)
            if let nested = leg.legs, !nested.isEmpty {
                result.append(contentsOf: flattenedNonMultiLegChildren(nested))
            }
        }
        return result
    }

    private static func reduces(_ held: [String: Decimal], with required: [String: Decimal]) -> Bool {
        guard !required.isEmpty else {
            return false
        }
        return required.allSatisfy { symbol, signedQty in
            guard signedQty != 0 else {
                return true
            }
            let heldQty = held[symbol] ?? .zero
            return heldQty != 0
                && (heldQty > 0) != (signedQty > 0)
                && abs(heldQty) >= abs(signedQty)
        }
    }

    private struct Fill {
        let symbol: String
        let quantity: Decimal
        let isExplicitClose: Bool
    }

    private struct Event {
        let date: Date
        let orderSubmittedAt: Date
        let isFill: Bool
        let order: AlpacaOrder
        let parsed: OrderOptionStrategy.ParsedLegs?
        let fills: [Fill]
    }

    private static func fills(of order: AlpacaOrder) -> [Fill] {
        let parts: [AlpacaOrder]
        let isFullyFilledCombination: Bool
        if order.isMultiLegOptionOrder {
            parts = order.legs ?? []
            let combinations = positiveDecimal(order.quantity) ?? positiveDecimal(order.filledQuantity)
            let filledCombinations = positiveDecimal(order.filledQuantity)
            isFullyFilledCombination = combinations != nil && filledCombinations == combinations
        } else {
            parts = [order]
            isFullyFilledCombination = false
        }

        return parts.compactMap { part in
            let filled: Decimal
            if let explicit = positiveDecimal(part.filledQuantity) {
                filled = explicit
            } else if isFullyFilledCombination,
                      (part.filledQuantity?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                      let qty = positiveDecimal(part.quantity) {
                filled = qty
            } else {
                return nil
            }

            let symbol: String
            if let contract = OCCOptionSymbol(part.symbol) {
                symbol = contract.symbol
            } else if part.assetClass?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "us_equity" {
                let normalized = part.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard !normalized.isEmpty else {
                    return nil
                }
                symbol = normalized
            } else {
                return nil
            }

            let isExplicitClose = part.positionIntent?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .hasSuffix("_to_close") ?? false

            switch part.side?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "buy":
                return Fill(symbol: symbol, quantity: filled, isExplicitClose: isExplicitClose)
            case "sell":
                return Fill(symbol: symbol, quantity: -filled, isExplicitClose: isExplicitClose)
            default:
                return nil
            }
        }
    }

    private static func positiveDecimal(_ text: String?) -> Decimal? {
        guard let value = NumberParser.decimal(from: text), !value.isNaN, value > 0 else {
            return nil
        }
        return value
    }
}
