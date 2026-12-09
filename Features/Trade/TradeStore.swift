import Foundation
import Observation
import RxSwift

struct TradeContext: Sendable {
    let account: AlpacaAccount
    let asset: AlpacaAsset
    let position: Holding?
    let snapshot: AlpacaStockSnapshot?
    let feed: AlpacaMarketDataFeed
    let activeSession: MarketSessionKind?
}

struct TradeSeedContext: Sendable {
    let account: AlpacaAccount?
    let asset: AlpacaAsset?
    let position: Holding?
    let latestQuote: AlpacaRealtimeQuote?
    let latestTrade: AlpacaRealtimeTrade?
    let feed: AlpacaMarketDataFeed

    init(
        account: AlpacaAccount? = nil,
        asset: AlpacaAsset? = nil,
        position: Holding? = nil,
        latestQuote: AlpacaRealtimeQuote? = nil,
        latestTrade: AlpacaRealtimeTrade? = nil,
        feed: AlpacaMarketDataFeed = .iex
    ) {
        self.account = account
        self.asset = asset
        self.position = position
        self.latestQuote = latestQuote
        self.latestTrade = latestTrade
        self.feed = feed
    }
}

enum TradeSizingMode: String, CaseIterable, Identifiable {
    case shares
    case notional

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shares:
            "Shares"
        case .notional:
            "Amount"
        }
    }
}

enum TradeExecutionPriceSource: Equatable {
    case limit
    case ask
    case bid
    case last
}

enum TradeValidationIssueKind: Equatable {
    case generic
    case missingInput
    case missingTakeProfitOrStopLoss
    case invalidTakeProfitStopLoss
    case notionalBelowMinimum
    case notionalBelowOneShare
    case buyExceedsBuyingPower
    case sellExceedsPosition
    case shortExceedsBuyingPower
    case fractionalShortSaleUnsupported
}

struct TradeValidationIssue: Equatable {
    let kind: TradeValidationIssueKind
    let message: String

    static func generic(_ message: String) -> TradeValidationIssue {
        TradeValidationIssue(kind: .generic, message: message)
    }
}

struct TradeValidationResult: Equatable {
    let issues: [TradeValidationIssue]
    let warnings: [String]

    static let empty = TradeValidationResult(issues: [], warnings: [])

    var errors: [String] {
        issues.map(\.message)
    }

    var firstIssue: TradeValidationIssue? {
        issues.first
    }

    var canSubmit: Bool {
        issues.isEmpty
    }
}

private enum TradeQuoteStreamUpdate {
    case connection(AssetRealtimeConnectionStatus)
    case trade(AlpacaRealtimeTrade)
    case quote(AlpacaRealtimeQuote)
}

private struct TradeContextRequest: Equatable {
    let symbol: String
    let feed: AlpacaMarketDataFeed
    let force: Bool
}

private enum TradeContextLoadEvent {
    case success(symbol: String, context: TradeContext)
    case snapshot(symbol: String, snapshot: AlpacaResolvedStockSnapshot)
    case failure(symbol: String, error: Error)
}

@MainActor
@Observable
final class TradeStore {
    static let minimumNotionalOrderAmount = Decimal(1)
    static let marketBuySharesCollar = Decimal(103) / Decimal(100)
    static let marketSellCollar = Decimal(97) / Decimal(100)

    var draft: OrderDraft {
        didSet { refreshDerivedState() }
    }
    var sizingMode: TradeSizingMode
    /// Optional user-controlled margin/shorting switch. Always defaults to `false` (cash & spot only).
    private(set) var isMarginEnabled = false {
        didSet {
            if isMarginEnabled != oldValue {
                refreshDerivedState()
            }
        }
    }
    /// The broker's own estimate of the largest order, for the symbol and side in `orderLimitsRequestServed`.
    /// Only brokers declaring `.orderLimits` provide one; otherwise orders are sized from buying power.
    private(set) var orderLimits: BrokerOrderLimits? {
        didSet {
            if orderLimits != oldValue {
                refreshDerivedState()
            }
        }
    }
    private var orderLimitsRequestServed: TradeOrderLimitsRequest?
    /// Account the current limits were estimated for; limits never carry over to another account.
    private var orderLimitsAccountID: String?
    private var activeAccountID: String?
    @ObservationIgnored private var orderLimitsGeneration: UInt64 = 0
    private(set) var orderLimitsRefreshToken: UInt64 = 0
    /// User-level preference from Settings controlling whether fractional shares / notional sizing are enabled.
    private(set) var allowsFractionalShares = true {
        didSet {
            if allowsFractionalShares != oldValue {
                refreshDerivedState()
            }
        }
    }
    /// Whether the active broker execution route supports multi-leg bracket TP/SL orders.
    private(set) var supportsBracketOrders = true {
        didSet {
            if supportsBracketOrders != oldValue {
                refreshDerivedState()
            }
        }
    }
    var context: TradeContext? {
        didSet { refreshDerivedState() }
    }
    var realtimeQuote: AlpacaRealtimeQuote? {
        didSet { refreshDerivedState() }
    }
    var realtimeTrade: AlpacaRealtimeTrade? {
        didSet { refreshDerivedState() }
    }
    var feed: AlpacaMarketDataFeed = .iex
    var quoteConnectionStatus: AssetRealtimeConnectionStatus = .disconnected
    var isLoadingContext = false {
        didSet { refreshDerivedState() }
    }
    var isSubmitting = false
    var message: String?
    var activeQuickFillPercent: Decimal?
    private(set) var contextErrorMessage: String?
    var submittedOrder: AlpacaOrder?
    private var locale = AppLocale.current
    private var optimisticAccount: AlpacaAccount?
    private var optimisticAsset: AlpacaAsset?
    private var optimisticPosition: Holding?
    private var estimatedNotionalSnapshot: Decimal?
    private var estimatedQuantitySnapshot: Decimal?
    private var estimatedExecutionPriceSnapshot: Decimal?
    private var estimatedExecutionPriceSourceSnapshot: TradeExecutionPriceSource?
    private var validationSnapshot: TradeValidationResult = .empty

    @ObservationIgnored private var contextSymbol: String?
    @ObservationIgnored private var contextDisposeBag = DisposeBag()
    @ObservationIgnored private let contextRequestSubject = PublishSubject<TradeContextRequest>()
    @ObservationIgnored private var isContextPipelineBound = false
    @ObservationIgnored private var quoteDisposeBag = DisposeBag()
    @ObservationIgnored private var quoteSymbol: String?
    @ObservationIgnored private var quoteFeed: AlpacaMarketDataFeed?
    @ObservationIgnored private let quoteScheduler = SerialDispatchQueueScheduler(qos: .userInitiated)

    init(
        symbol: String? = nil,
        side: OrderSide = .buy,
        orderType: OrderType = .market,
        extendedHours: Bool? = nil,
        sizingMode: TradeSizingMode? = nil,
        allowsFractionalShares: Bool = true,
        seed: TradeSeedContext? = nil
    ) {
        self.allowsFractionalShares = allowsFractionalShares
        var draft = OrderDraft()
        if let symbol {
            draft.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }
        draft.side = side
        draft.orderType = orderType
        // Extended hours is opt-in; the user turns it on with the toggle in the order card.
        draft.extendedHours = extendedHours ?? false
        feed = seed?.feed ?? .iex
        optimisticAccount = seed?.account
        optimisticAsset = seed?.asset
        optimisticPosition = seed?.position
        realtimeQuote = seed?.latestQuote
        realtimeTrade = seed?.latestTrade
        if let account = seed?.account, let asset = seed?.asset {
            context = TradeContext(
                account: account,
                asset: asset,
                position: seed?.position,
                snapshot: nil,
                feed: seed?.feed ?? .iex,
                activeSession: nil
            )
        }
        self.draft = draft
        self.sizingMode = sizingMode ?? (draft.notionalText.isEmpty ? .shares : .notional)
        refreshDerivedState()
    }

    func updateLocale(_ locale: Locale) {
        let resolvedLocale = AppLocale.resolvedLocale(for: locale)
        guard self.locale.identifier != resolvedLocale.identifier else {
            return
        }

        self.locale = resolvedLocale
        refreshDerivedState()
    }

    var normalizedSymbol: String {
        draft.normalizedSymbol
    }

    var assetDisplayName: String {
        currentAsset?.name?.displayAssetName ?? AppFormatter.placeholder
    }

    var bidPrice: Decimal? {
        Self.positivePriceDecimal(realtimeQuote?.bidPrice)
            ?? Self.positivePriceDecimal(context?.snapshot?.latestQuote?.bidPrice)
    }

    var askPrice: Decimal? {
        Self.positivePriceDecimal(realtimeQuote?.askPrice)
            ?? Self.positivePriceDecimal(context?.snapshot?.latestQuote?.askPrice)
    }

    var lastPrice: Decimal? {
        Self.positivePriceDecimal(realtimeTrade?.price)
            ?? Self.positivePriceDecimal(context?.snapshot?.latestTrade?.price)
            ?? Self.positivePriceDecimal(context?.snapshot?.minuteBar?.close)
            ?? Self.positivePriceDecimal(context?.snapshot?.dailyBar?.close)
            ?? Self.positivePriceDecimal(context?.snapshot?.previousDailyBar?.close)
            ?? positionCurrentPrice
    }

    private var positionCurrentPrice: Decimal? {
        guard let price = NumberParser.decimal(from: currentPosition?.currentPrice), price > 0 else {
            return nil
        }
        return price
    }

    var defaultLimitReferencePrice: Decimal? {
        if let bidPrice, let askPrice, bidPrice > 0, askPrice > 0, bidPrice <= askPrice {
            let mid = (bidPrice + askPrice) / 2
            if isReasonableQuote(mid, relativeTo: lastPrice) {
                return mid
            }
        }
        return lastPrice ?? askPrice ?? bidPrice
    }

    var bidSize: Double? {
        realtimeQuote?.bidSize
            ?? context?.snapshot?.latestQuote?.bidSize
    }

    var askSize: Double? {
        realtimeQuote?.askSize
            ?? context?.snapshot?.latestQuote?.askSize
    }

    var quoteTimestamp: String? {
        realtimeTrade?.timestamp
            ?? context?.snapshot?.latestTrade?.timestamp
            ?? realtimeQuote?.timestamp
            ?? context?.snapshot?.latestQuote?.timestamp
    }

    var currencyCode: String {
        currentAccount?.currency ?? "USD"
    }

    /// Cash buying power available without borrowing on margin.
    /// Uses the conservative floor across `nonMarginableBuyingPower`, `cash`, and total `buyingPower`.
    var cashBuyingPower: Decimal? {
        guard let account = currentAccount else {
            return nil
        }

        let nonMarginable = NumberParser.decimal(from: account.nonMarginableBuyingPower)
        let accountCash = NumberParser.decimal(from: account.cash)
        let totalBP = NumberParser.decimal(from: account.buyingPower)

        let cashBounds = [nonMarginable, accountCash].compactMap { $0 }
        if let minCashBound = cashBounds.min() {
            if let totalBP {
                return max(min(minCashBound, totalBP), 0)
            }
            return max(minCashBound, 0)
        }

        return totalBP.map { max($0, 0) }
    }

    /// Maximum buying power allowed by the brokerage account (may include margin for marginable assets).
    var accountBuyingPower: Decimal? {
        if currentAsset?.marginable == false,
           let nonMarginable = NumberParser.decimal(from: currentAccount?.nonMarginableBuyingPower) {
            return max(nonMarginable, 0)
        }
        guard let raw = NumberParser.decimal(from: currentAccount?.buyingPower) else {
            return nil
        }
        return max(raw, 0)
    }

    /// Whether the account has margin leverage beyond cash.
    var accountSupportsMargin: Bool {
        if let multiplier = NumberParser.decimal(from: currentAccount?.multiplier), multiplier > 1 {
            return true
        }
        if let accountBP = accountBuyingPower, let cashBP = cashBuyingPower, accountBP > cashBP {
            return true
        }
        return false
    }

    /// Whether the optional margin/shorting toggle is relevant and usable for the current side and asset.
    var canToggleMarginMode: Bool {
        switch draft.side {
        case .buy:
            guard accountSupportsMargin, currentAsset?.marginable != false else {
                return false
            }
            guard let accountBP = accountBuyingPower else {
                return false
            }
            return accountBP > (cashBuyingPower ?? 0)
        case .sell:
            return availableSellQuantity <= 0 && canOpenShortPosition && (accountBuyingPower ?? 0) > 0
        }
    }

    /// Whether short-selling via margin mode is currently active on the Sell side.
    var isShortSellModeActive: Bool {
        draft.side == .sell && isMarginEnabled && availableSellQuantity <= 0 && canOpenShortPosition
    }

    /// Active buying power based on whether the user opted into margin mode.
    var effectiveBuyingPower: Decimal? {
        isMarginEnabled ? (accountBuyingPower ?? cashBuyingPower) : cashBuyingPower
    }

    /// Default buying power used for display and quick-fill (cash-only unless user enables margin mode).
    var buyingPower: Decimal? {
        effectiveBuyingPower
    }

    func setMarginEnabled(_ enabled: Bool) {
        let nextValue = enabled && canToggleMarginMode
        guard isMarginEnabled != nextValue else {
            return
        }

        message = nil
        activeQuickFillPercent = nil
        isMarginEnabled = nextValue

        if isShortSellModeActive, sizingMode == .notional {
            sizingMode = .shares
            var nextDraft = draft
            nextDraft.notionalText = ""
            if draft != nextDraft {
                draft = nextDraft
            }
        }

        if !canUseTakeProfitStopLoss, draft.takeProfitStopLossEnabled {
            var nextDraft = draft
            nextDraft.takeProfitStopLossEnabled = false
            if draft != nextDraft {
                draft = nextDraft
            }
        }
    }

    var cash: Decimal? {
        NumberParser.decimal(from: currentAccount?.cash)
    }

    var positionQuantity: Decimal {
        NumberParser.decimal(from: currentPosition?.quantity) ?? 0
    }

    /// A buy that only reduces an existing short; it may use account buying power
    /// without being a margin purchase.
    var isClosingShortPosition: Bool {
        draft.side == .buy
            && positionQuantity < 0
            && estimatedQuantity.map { $0 <= abs(positionQuantity) } == true
    }

    var availableSellQuantity: Decimal {
        guard positionQuantity > 0 else {
            return 0
        }
        if let available = NumberParser.decimal(from: currentPosition?.quantityAvailable) {
            return max(min(available, positionQuantity), 0)
        }
        return positionQuantity
    }

    var positionMarketValue: Decimal {
        NumberParser.decimal(from: currentPosition?.marketValue) ?? 0
    }

    var availableSellMarketValue: Decimal {
        guard availableSellQuantity > 0 else {
            return 0
        }
        if let price = estimatedExecutionPrice, price > 0 {
            return availableSellQuantity * price
        }
        if positionQuantity > 0, positionMarketValue > 0 {
            return positionMarketValue * (availableSellQuantity / positionQuantity)
        }
        return 0
    }

    var assetSupportsFractionalShares: Bool {
        currentAsset?.fractionable ?? true
    }

    var assetSupportsExtendedHoursFractionalShares: Bool {
        guard assetSupportsFractionalShares else { return false }
        guard let attributes = currentAsset?.attributes else { return true }
        return attributes.contains("fractional_eh_enabled")
    }

    var supportsFractionalShares: Bool {
        allowsFractionalShares && assetSupportsFractionalShares
    }

    var supportsExtendedHoursFractionalShares: Bool {
        allowsFractionalShares && assetSupportsExtendedHoursFractionalShares
    }

    /// Allows full liquidation on Sell Max when the user already holds fractional dust,
    /// even when the global fractional-shares preference is turned off.
    var canLiquidateFractionalPositionOnSellMax: Bool {
        guard draft.side == .sell,
              availableSellQuantity > 0,
              availableSellQuantity.isFractional,
              assetSupportsFractionalShares,
              !draft.takeProfitStopLossEnabled,
              draft.timeInForce == .day else {
            return false
        }
        if draft.extendedHours {
            return assetSupportsExtendedHoursFractionalShares
        }
        return true
    }

    func setAllowsFractionalShares(_ enabled: Bool) {
        guard allowsFractionalShares != enabled else {
            return
        }
        allowsFractionalShares = enabled
        if !enabled {
            activeQuickFillPercent = nil
            var nextDraft = draft
            if let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText),
               qty.isFractional,
               !(canLiquidateFractionalPositionOnSellMax && qty == availableSellQuantity) {
                let floored = Self.rounded(qty, scale: 0, mode: .down)
                nextDraft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
            }
            if draft != nextDraft {
                draft = nextDraft
            }
        }
    }

    var maxShareInputScale: Int {
        allowsFractionalShares ? orderShareInputScale : 0
    }

    /// Share precision for manually typed quantities. Typing a decimal point opts into fractional shares,
    /// so this ignores the preference and only honors what the asset and current order accept.
    var manualShareInputScale: Int {
        orderShareInputScale
    }

    /// Whether a hand-typed decimal point should turn the fractional-shares preference on.
    var canEnableFractionalSharesByInput: Bool {
        !allowsFractionalShares && orderShareInputScale > 0
    }

    private var orderShareInputScale: Int {
        guard assetSupportsFractionalShares else { return 0 }
        if draft.takeProfitStopLossEnabled {
            return 0
        }
        if draft.timeInForce != .day {
            return 0
        }
        if draft.extendedHours && !assetSupportsExtendedHoursFractionalShares {
            return 0
        }
        return 6
    }

    func setSupportsBracketOrders(_ supported: Bool) {
        guard supportsBracketOrders != supported else { return }
        supportsBracketOrders = supported
        if !supported, draft.takeProfitStopLossEnabled {
            var nextDraft = draft
            nextDraft.takeProfitStopLossEnabled = false
            if draft != nextDraft {
                draft = nextDraft
            }
        }
    }

    var canUseTakeProfitStopLoss: Bool {
        guard supportsBracketOrders, draft.orderType == .limit else {
            return false
        }
        switch draft.side {
        case .buy:
            return !isClosingShortPosition
        case .sell:
            return isShortSellModeActive
        }
    }

    var limitPriceDecimal: Decimal? {
        NumberParser.decimal(from: NumberText.trimTrailingZeros(draft.limitPriceText)).flatMap { $0 > 0 ? $0 : nil }
    }

    var takeProfitPriceDecimal: Decimal? {
        NumberParser.decimal(from: NumberText.trimTrailingZeros(draft.takeProfitPriceText)).flatMap { $0 > 0 ? $0 : nil }
    }

    var stopLossPriceDecimal: Decimal? {
        NumberParser.decimal(from: NumberText.trimTrailingZeros(draft.stopLossPriceText)).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Signed expected return fraction at the Take-Profit price relative to the limit entry price.
    var takeProfitReturnFraction: Double? {
        guard let limit = limitPriceDecimal, limit > 0,
              let tp = takeProfitPriceDecimal else {
            return nil
        }
        let delta = draft.side == .buy ? (tp - limit) : (limit - tp)
        return NSDecimalNumber(decimal: delta / limit).doubleValue
    }

    /// Signed expected return fraction at the Stop-Loss price relative to the limit entry price.
    var stopLossReturnFraction: Double? {
        guard let limit = limitPriceDecimal, limit > 0,
              let sl = stopLossPriceDecimal else {
            return nil
        }
        let delta = draft.side == .buy ? (sl - limit) : (limit - sl)
        return NSDecimalNumber(decimal: delta / limit).doubleValue
    }

    var estimatedTakeProfitPnL: Decimal? {
        guard let qty = estimatedQuantity, qty > 0,
              let limit = limitPriceDecimal, limit > 0,
              let tp = takeProfitPriceDecimal else {
            return nil
        }
        return (draft.side == .buy ? (tp - limit) : (limit - tp)) * qty
    }

    var estimatedStopLossPnL: Decimal? {
        guard let qty = estimatedQuantity, qty > 0,
              let limit = limitPriceDecimal, limit > 0,
              let sl = stopLossPriceDecimal else {
            return nil
        }
        return (draft.side == .buy ? (sl - limit) : (limit - sl)) * qty
    }

    /// Reward-to-risk ratio when both TP and SL are on valid sides of the limit entry price.
    var takeProfitStopLossRiskRewardRatio: Decimal? {
        guard let limit = limitPriceDecimal, limit > 0,
              let tp = takeProfitPriceDecimal,
              let sl = stopLossPriceDecimal else {
            return nil
        }
        let reward = draft.side == .buy ? (tp - limit) : (limit - tp)
        let risk = draft.side == .buy ? (limit - sl) : (sl - limit)
        guard reward > 0, risk > 0 else {
            return nil
        }
        return reward / risk
    }

    /// Whether the current Market order routes as a marketable extended-hours limit order (±3% protective collar)
    /// so it can execute immediately during Pre-Market, Regular Hours, and After-Hours on Alpaca.
    var usesMarketExtendedHoursExecution: Bool {
        draft.orderType == .market && draft.extendedHours
    }

    /// Alpaca-compliant protective limit price used when executing a Market order with extended hours enabled.
    var marketExtendedHoursLimitPrice: Decimal? {
        guard usesMarketExtendedHoursExecution else {
            return nil
        }
        return Self.protectiveMarketLimitPrice(
            referencePrice: estimatedExecutionPrice,
            side: draft.side
        )
    }

    /// Whether a notional (USD amount) input converts into whole shares because fractional shares are disabled.
    var usesWholeShareNotionalConversion: Bool {
        !allowsFractionalShares
            && draft.orderType == .market
            && Self.positiveSizeDecimal(from: draft.notionalText) != nil
    }

    /// Builds the exact Alpaca-compliant wire draft for submission.
    /// - Regular market orders pass through unchanged when fractional shares are enabled.
    /// - Market orders in USD amount mode with `allowsFractionalShares == false` convert to whole-share `qty`.
    /// - Market orders with `extendedHours == true` convert to a DAY marketable limit order with ±3% price protection
    ///   (Alpaca rejects `type == "market"` or `notional` combined with `extended_hours == true`).
    func resolvedSubmissionDraft(for orderDraft: OrderDraft) -> OrderDraft {
        if orderDraft.orderType == .market, orderDraft.extendedHours {
            var wire = orderDraft
            wire.orderType = .limit
            wire.timeInForce = .day
            wire.extendedHours = true

            guard let limitPrice = Self.protectiveMarketLimitPrice(
                referencePrice: estimatedExecutionPrice,
                side: orderDraft.side
            ) else {
                wire.limitPriceText = ""
                return wire
            }

            wire.limitPriceText = Self.apiPriceNumber(limitPrice)

            // Alpaca does not accept `notional` on limit / extended-hours orders; convert cleanly to `qty`.
            if let notional = Self.positiveSizeDecimal(from: orderDraft.notionalText) {
                let scale = (allowsFractionalShares && assetSupportsExtendedHoursFractionalShares) ? 6 : 0
                let conversionPrice = orderDraft.side == .buy ? limitPrice : (estimatedExecutionPrice ?? limitPrice)
                var qty = conversionPrice > 0 ? Self.rounded(notional / conversionPrice, scale: scale, mode: .down) : 0
                if orderDraft.side == .buy, qty * limitPrice > notional {
                    qty = max(qty - Self.decimalStep(scale: scale), 0)
                } else if orderDraft.side == .sell, availableSellQuantity > 0, qty > availableSellQuantity {
                    qty = Self.rounded(availableSellQuantity, scale: scale, mode: .down)
                }
                wire.notionalText = ""
                wire.quantityText = qty > 0 ? Self.apiNumber(qty, scale: scale, mode: .down) : ""
            }

            return wire
        }

        if !allowsFractionalShares,
           orderDraft.orderType == .market,
           let notional = Self.positiveSizeDecimal(from: orderDraft.notionalText) {
            var wire = orderDraft
            wire.notionalText = ""
            let conversionPrice = orderDraft.side == .buy
                ? Self.protectiveMarketLimitPrice(referencePrice: estimatedExecutionPrice, side: .buy)
                : estimatedExecutionPrice
            if let price = conversionPrice, price > 0 {
                var qty = Self.rounded(notional / price, scale: 0, mode: .down)
                if orderDraft.side == .sell, availableSellQuantity > 0, qty > availableSellQuantity {
                    qty = Self.rounded(availableSellQuantity, scale: 0, mode: .down)
                }
                wire.quantityText = qty > 0 ? Self.apiNumber(qty, scale: 0, mode: .down) : ""
            } else {
                wire.quantityText = ""
            }
            return wire
        }

        return orderDraft
    }

    var marketReferencePrice: Decimal? {
        lastPrice ?? defaultLimitReferencePrice
    }

    var limitPriceDeltaFraction: Double? {
        guard draft.orderType.requiresLimitPrice,
              let limitPrice = NumberParser.decimal(from: draft.limitPriceText),
              limitPrice > 0,
              let reference = marketReferencePrice,
              reference > 0 else {
            return nil
        }

        let delta = (limitPrice - reference) / reference
        return NSDecimalNumber(decimal: delta).doubleValue
    }

    var canUseNotionalSizing: Bool {
        guard supportsNotionalOrder else { return false }
        if draft.extendedHours {
            return assetSupportsExtendedHoursFractionalShares
        }
        return assetSupportsFractionalShares
    }

    var canOpenShortPosition: Bool {
        currentAccount?.shortingEnabled == true && currentAsset?.shortable == true
    }

    /// Execution price used for Buy share quick-fill.
    /// - Limit orders require an explicit positive limit price (never silently fall back to market ask).
    /// - Market orders apply a 3% protective collar (matching the exact rounded extended-hours protective limit price when enabled).
    var buyQuickFillSharePrice: Decimal? {
        if draft.orderType.requiresLimitPrice {
            guard let limitPrice = NumberParser.decimal(from: draft.limitPriceText), limitPrice > 0 else {
                return nil
            }
            return limitPrice
        }

        if let protectiveLimit = marketExtendedHoursLimitPrice {
            return protectiveLimit
        }

        guard let price = estimatedExecutionPrice, price > 0 else {
            return nil
        }
        return price * Self.marketBuySharesCollar
    }

    var sellQuickFillQuantityBase: Decimal? {
        if availableSellQuantity > 0 {
            return availableSellQuantity
        }

        guard isShortSellModeActive else {
            return nil
        }
        if let maxShort = activeOrderLimits?.maxShortQuantity {
            if let buyingPower = accountBuyingPower,
               buyingPower > 0,
               let price = shortOrderReferencePrice,
               price > 0 {
                return min(maxShort, buyingPower / price)
            }
            return maxShort
        }
        guard let buyingPower = accountBuyingPower,
              buyingPower > 0,
              let price = shortOrderReferencePrice,
              price > 0 else {
            return nil
        }

        return buyingPower / price
    }

    // MARK: - Broker order limits

    /// What to ask the broker for the current order, or `nil` when no estimate applies.
    /// The price is rounded up to three significant digits so live quote ticks do not trigger a request each.
    var orderLimitsRequest: TradeOrderLimitsRequest? {
        guard !normalizedSymbol.isEmpty else { return nil }
        let price: Decimal?
        switch draft.side {
        case .buy:
            guard !isClosingShortPosition else { return nil }
            price = buyQuickFillSharePrice
        case .sell:
            guard positionQuantity <= 0, availableSellQuantity <= 0, canOpenShortPosition else { return nil }
            price = shortOrderReferencePrice
        }
        guard let price, price > 0 else { return nil }
        return TradeOrderLimitsRequest(
            symbol: normalizedSymbol,
            side: draft.side,
            price: Self.significantDigits(price, 3)
        )
    }

    /// Limits that still describe the current account, symbol, side, and price (never reused after price increases).
    var activeOrderLimits: BrokerOrderLimits? {
        guard let served = orderLimitsRequestServed,
              orderLimitsAccountID == activeAccountID,
              served.symbol == normalizedSymbol,
              served.side == draft.side,
              let currentRequest = orderLimitsRequest,
              currentRequest.price <= served.price else {
            return nil
        }
        return orderLimits
    }

    private var rawMaxBuyQuantityFromLimits: Decimal? {
        guard draft.side == .buy, let limits = activeOrderLimits else { return nil }
        return isMarginEnabled ? limits.maxMarginBuyQuantity : limits.maxCashBuyQuantity
    }

    /// Largest buy the broker estimated for the current funding mode, when it gave one.
    var maxBuyQuantityFromLimits: Decimal? {
        guard !isClosingShortPosition else { return nil }
        return rawMaxBuyQuantityFromLimits
    }

    private func effectiveBuyMaxShares(buyingPower: Decimal, price: Decimal) -> Decimal {
        let bpMax = buyingPower / price
        guard let maxBuy = rawMaxBuyQuantityFromLimits else {
            return bpMax
        }
        if positionQuantity < 0 {
            let coverCap = min(bpMax, abs(positionQuantity))
            return min(bpMax, max(maxBuy, coverCap))
        }
        return min(bpMax, maxBuy)
    }

    private func effectiveBuyMaxNotional(buyingPower: Decimal, price: Decimal?) -> Decimal {
        guard rawMaxBuyQuantityFromLimits != nil, let price, price > 0 else {
            return buyingPower
        }
        let maxShares = effectiveBuyMaxShares(buyingPower: buyingPower, price: price)
        return min(buyingPower, maxShares * price)
    }

    func setActiveAccountID(_ accountID: String?) {
        guard activeAccountID != accountID else { return }
        activeAccountID = accountID
        invalidateOrderLimits(forAccountID: accountID)
    }

    func invalidateOrderLimits(forAccountID accountID: String? = nil, refresh: Bool = false) {
        orderLimitsGeneration &+= 1
        orderLimitsRequestServed = nil
        orderLimits = nil
        orderLimitsAccountID = accountID ?? activeAccountID
        if refresh {
            orderLimitsRefreshToken &+= 1
        }
    }

    /// Asks the broker for its order limits when the active account offers them; otherwise clears them.
    func loadOrderLimits(for request: TradeOrderLimitsRequest?, app: AppModel) async {
        await loadOrderLimits(
            for: request,
            accountID: app.activeAccountContext?.identityID,
            isEnabled: app.isBrokerFeatureEnabled(.orderLimits),
            session: app.brokerRuntime.session,
            currentAccountID: { app.activeAccountContext?.identityID }
        )
    }

    func loadOrderLimits(
        for request: TradeOrderLimitsRequest?,
        accountID: String?,
        isEnabled: Bool,
        session: (any BrokerSession)?,
        debounce: Duration = .milliseconds(400),
        currentAccountID: () -> String?
    ) async {
        orderLimitsGeneration &+= 1
        let generation = orderLimitsGeneration
        activeAccountID = accountID
        guard let request, isEnabled, let session else {
            orderLimitsRequestServed = nil
            orderLimits = nil
            orderLimitsAccountID = accountID
            return
        }
        let priceIncreased = orderLimitsRequestServed.map { request.price > $0.price } ?? false
        if orderLimitsAccountID != accountID
            || orderLimitsRequestServed?.symbol != request.symbol
            || orderLimitsRequestServed?.side != request.side
            || priceIncreased {
            orderLimitsRequestServed = nil
            orderLimits = nil
            orderLimitsAccountID = accountID
        }
        // Let typing and quote ticks settle before asking; a newer request cancels this one.
        if debounce > .zero {
            try? await Task.sleep(for: debounce)
        }
        guard !Task.isCancelled, orderLimitsGeneration == generation else { return }
        do {
            let limits = try await session.orderLimits(symbol: request.symbol, side: request.side, price: request.price)
            guard !Task.isCancelled,
                  orderLimitsGeneration == generation,
                  currentAccountID() == accountID,
                  self.orderLimitsRequest == request else { return }
            orderLimitsAccountID = accountID
            orderLimitsRequestServed = request
            orderLimits = limits
        } catch {
            guard !Task.isCancelled, orderLimitsGeneration == generation else { return }
            // Without an estimate the screen falls back to buying power; the broker still checks on submit.
            orderLimitsRequestServed = nil
            orderLimits = nil
        }
    }

    /// Sets limits directly; for previews and tests.
    func setOrderLimits(_ limits: BrokerOrderLimits?, for request: TradeOrderLimitsRequest?) {
        orderLimitsGeneration &+= 1
        orderLimitsAccountID = activeAccountID
        orderLimitsRequestServed = request
        orderLimits = limits
    }

    /// `value` rounded up to `digits` significant digits (357.46 -> 358, 25.137 -> 25.2).
    static func significantDigits(_ value: Decimal, _ digits: Int) -> Decimal {
        guard value > 0 else { return value }
        var exponent = 0
        var scaled = value
        while scaled >= 10 { scaled /= 10; exponent += 1 }
        while scaled < 1 { scaled *= 10; exponent -= 1 }
        var input = value
        var result = Decimal()
        NSDecimalRound(&result, &input, digits - 1 - exponent, .up)
        return result
    }

    var sellQuickFillNotionalBase: Decimal? {
        guard availableSellQuantity > 0 else {
            return nil
        }
        let value = availableSellMarketValue
        return value > 0 ? value : nil
    }

    var quickFillAvailable: Bool {
        switch sizingMode {
        case .notional:
            guard canUseNotionalSizing else { return false }
            switch draft.side {
            case .buy:
                guard let buyBP = effectiveBuyingPower else { return false }
                let maxNotional = effectiveBuyMaxNotional(buyingPower: buyBP, price: buyQuickFillSharePrice)
                return Self.rounded(maxNotional, scale: 2, mode: .down) >= Self.minimumNotionalOrderAmount
            case .sell:
                guard availableSellQuantity > 0 else { return false }
                if let base = sellQuickFillNotionalBase,
                   Self.rounded(base, scale: 2, mode: .down) >= Self.minimumNotionalOrderAmount {
                    return true
                }
                return Self.rounded(availableSellQuantity, scale: maxShareInputScale, mode: .down) > 0
            }
        case .shares:
            switch draft.side {
            case .buy:
                guard let buyBP = effectiveBuyingPower,
                      buyBP > 0,
                      let price = buyQuickFillSharePrice,
                      price > 0 else {
                    return false
                }
                let maxShares = effectiveBuyMaxShares(buyingPower: buyBP, price: price)
                return Self.rounded(maxShares, scale: maxShareInputScale, mode: .down) > 0
            case .sell:
                guard let base = sellQuickFillQuantityBase else { return false }
                let scale: Int
                if availableSellQuantity > 0 {
                    scale = canLiquidateFractionalPositionOnSellMax ? 6 : maxShareInputScale
                } else {
                    scale = 0
                }
                return Self.rounded(base, scale: scale, mode: .down) > 0
            }
        }
    }

    var activeInputText: String {
        switch sizingMode {
        case .shares:
            draft.quantityText
        case .notional:
            draft.notionalText
        }
    }

    var estimatedNotional: Decimal? {
        estimatedNotionalSnapshot
    }

    var estimatedQuantity: Decimal? {
        estimatedQuantitySnapshot
    }

    var estimatedExecutionPrice: Decimal? {
        estimatedExecutionPriceSnapshot
    }

    var estimatedExecutionPriceSource: TradeExecutionPriceSource? {
        estimatedExecutionPriceSourceSnapshot
    }

    var validation: TradeValidationResult {
        validationSnapshot
    }

    var supportsNotionalOrder: Bool {
        draft.orderType == .market && draft.timeInForce == .day
    }

    private var currentAccount: AlpacaAccount? {
        context?.account ?? optimisticAccount
    }

    private var currentAsset: AlpacaAsset? {
        context?.asset ?? optimisticAsset
    }

    private var currentPosition: Holding? {
        context?.position ?? optimisticPosition
    }

    private func refreshDerivedState() {
        let resolvedExecution = calculateEstimatedExecutionPrice()
        let executionPrice = resolvedExecution.price
        let notional = calculateEstimatedNotional(executionPrice: executionPrice)
        let quantity = calculateEstimatedQuantity(executionPrice: executionPrice)

        if estimatedExecutionPriceSnapshot != executionPrice {
            estimatedExecutionPriceSnapshot = executionPrice
        }
        if estimatedExecutionPriceSourceSnapshot != resolvedExecution.source {
            estimatedExecutionPriceSourceSnapshot = resolvedExecution.source
        }
        if estimatedNotionalSnapshot != notional {
            estimatedNotionalSnapshot = notional
        }
        if estimatedQuantitySnapshot != quantity {
            estimatedQuantitySnapshot = quantity
        }

        let nextValidation = makeValidation(
            estimatedNotional: notional,
            estimatedQuantity: quantity,
            estimatedExecutionPrice: executionPrice
        )
        if validationSnapshot != nextValidation {
            validationSnapshot = nextValidation
        }
    }

    private func calculateEstimatedNotional(executionPrice: Decimal?) -> Decimal? {
        if let notional = Self.positiveSizeDecimal(from: draft.notionalText) {
            return notional
        }

        guard let quantity = Self.positiveSizeDecimal(from: draft.quantityText),
              let executionPrice,
              executionPrice > 0 else {
            return nil
        }

        return quantity * executionPrice
    }

    private func calculateEstimatedQuantity(executionPrice: Decimal?) -> Decimal? {
        if let quantity = Self.positiveSizeDecimal(from: draft.quantityText) {
            return quantity
        }

        guard let notional = Self.positiveSizeDecimal(from: draft.notionalText),
              let executionPrice,
              executionPrice > 0 else {
            return nil
        }

        let scale = allowsFractionalShares ? 6 : 0
        let conversionPrice: Decimal
        // Whole-share market buys size against the +3% protective price in every session so the fill
        // cannot exceed the entered USD amount (and cash-only buying power) when the price ticks up.
        if !allowsFractionalShares,
           draft.orderType == .market,
           draft.side == .buy,
           let protectiveLimit = Self.protectiveMarketLimitPrice(referencePrice: executionPrice, side: .buy) {
            conversionPrice = protectiveLimit
        } else {
            conversionPrice = executionPrice
        }
        var qty = Self.rounded(notional / conversionPrice, scale: scale, mode: .down)
        if draft.side == .sell, availableSellQuantity > 0, qty > availableSellQuantity {
            qty = Self.rounded(availableSellQuantity, scale: scale, mode: .down)
        }
        return qty
    }

    private func calculateEstimatedExecutionPrice() -> (price: Decimal?, source: TradeExecutionPriceSource?) {
        if draft.orderType.requiresLimitPrice,
           let limitPrice = NumberParser.decimal(from: draft.limitPriceText),
           limitPrice > 0 {
            return (limitPrice, .limit)
        }

        let referenceLast = lastPrice
        switch draft.side {
        case .buy:
            if let ask = askPrice, isReasonableQuote(ask, relativeTo: referenceLast) {
                return (ask, .ask)
            }
            if let referenceLast {
                return (referenceLast, .last)
            }
            if let bid = bidPrice {
                return (bid, .bid)
            }
            if let ask = askPrice {
                return (ask, .ask)
            }
            return (nil, nil)
        case .sell:
            if let bid = bidPrice, isReasonableQuote(bid, relativeTo: referenceLast) {
                return (bid, .bid)
            }
            if let referenceLast {
                return (referenceLast, .last)
            }
            if let ask = askPrice {
                return (ask, .ask)
            }
            if let bid = bidPrice {
                return (bid, .bid)
            }
            return (nil, nil)
        }
    }

    private func makeValidation(
        estimatedNotional: Decimal?,
        estimatedQuantity: Decimal?,
        estimatedExecutionPrice: Decimal?
    ) -> TradeValidationResult {
        var issues: [TradeValidationIssue] = []
        var warnings: [String] = []

        let submissionDraft = resolvedSubmissionDraft(for: draft)

        do {
            _ = try submissionDraft.requestPayload()
        } catch let error as OrderDraftError {
            if usesMarketExtendedHoursExecution, error == .missingLimitPrice {
                issues.append(.generic(L10n.Trade.executionPriceUnavailable(locale: locale)))
            } else if usesWholeShareNotionalConversion, error == .missingSize {
                if estimatedExecutionPrice == nil {
                    issues.append(.generic(L10n.Trade.executionPriceUnavailable(locale: locale)))
                } else {
                    issues.append(TradeValidationIssue(
                        kind: .notionalBelowOneShare,
                        message: L10n.Trade.notionalBelowOneShare(locale: locale)
                    ))
                }
            } else {
                issues.append(TradeValidationIssue(
                    kind: error.tradeValidationIssueKind,
                    message: error.errorDescription(locale: locale)
                ))
            }
        } catch {
            issues.append(.generic(error.localizedDescription))
        }

        guard let context else {
            if !isLoadingContext {
                issues.append(.generic(L10n.Trade.contextNotLoaded(locale: locale)))
            }
            return TradeValidationResult(issues: Self.unique(issues), warnings: Self.unique(warnings))
        }

        if context.account.tradingBlocked == true || context.account.accountBlocked == true || context.account.tradeSuspendedByUser == true {
            issues.append(.generic(L10n.Trade.accountTradingBlocked(locale: locale)))
        }

        if context.asset.tradable != true || context.asset.status?.lowercased() != "active" {
            issues.append(.generic(L10n.Trade.assetNotTradable(locale: locale)))
        }

        let requestedQuantity = estimatedQuantity
        let wireQuantity = Self.positiveSizeDecimal(from: submissionDraft.quantityText)
        let usesFractionalQuantity = (wireQuantity ?? requestedQuantity ?? Self.positiveSizeDecimal(from: draft.quantityText) ?? 0).isFractional
        let requestedNotional = Self.positiveSizeDecimal(from: draft.notionalText)
        let usesNotional = requestedNotional != nil
        if (usesFractionalQuantity || usesNotional), context.asset.fractionable != true {
            issues.append(.generic(L10n.Trade.assetNotFractionable(locale: locale)))
        }

        if draft.extendedHours, (usesFractionalQuantity || usesNotional), !assetSupportsExtendedHoursFractionalShares {
            issues.append(.generic(L10n.Trade.assetNotFractionable(locale: locale)))
        }

        if let requestedNotional, requestedNotional < Self.minimumNotionalOrderAmount {
            issues.append(TradeValidationIssue(
                kind: .notionalBelowMinimum,
                message: L10n.Trade.notionalBelowMinimum(locale: locale)
            ))
        }

        if usesFractionalQuantity, draft.timeInForce != .day {
            issues.append(.generic(L10n.Trade.fractionalRequiresDay(locale: locale)))
        }

        if usesNotional, draft.timeInForce != .day {
            issues.append(.generic(L10n.Trade.notionalRequiresDay(locale: locale)))
        }

        if draft.side == .buy {
            let maxAllowedBuyingPower = (isMarginEnabled || isClosingShortPosition)
                ? (accountBuyingPower ?? cashBuyingPower)
                : cashBuyingPower
            let requiredBuyNotional: Decimal? = {
                if usesMarketExtendedHoursExecution,
                   let wireQuantity,
                   let protectiveLimit = marketExtendedHoursLimitPrice {
                    return wireQuantity * protectiveLimit
                }
                return estimatedNotional
            }()
            let buyQuantity = wireQuantity ?? requestedQuantity
            let exceedsBrokerLimit = maxBuyQuantityFromLimits.map { maxBuy in
                if let buyQuantity {
                    return buyQuantity > maxBuy
                }
                return requestedNotional != nil && maxBuy <= 0
            } ?? false
            if exceedsBrokerLimit
                || (requiredBuyNotional.flatMap { required in maxAllowedBuyingPower.map { required > $0 } } ?? false) {
                issues.append(TradeValidationIssue(
                    kind: .buyExceedsBuyingPower,
                    message: L10n.Trade.buyExceedsBuyingPower(locale: locale)
                ))
            }
        } else if let requestedQuantity, requestedQuantity > availableSellQuantity {
            // Never allow selling more than an existing long position in a single order (Alpaca rejects long->short flips),
            // and never allow short selling unless the user explicitly enabled margin mode.
            if positionQuantity > 0 || !isMarginEnabled {
                issues.append(TradeValidationIssue(
                    kind: .sellExceedsPosition,
                    message: L10n.Trade.sellExceedsPosition(locale: locale)
                ))
            } else {
                let shortQuantity = requestedQuantity - max(positionQuantity, 0)
                let maxShortBuyingPower = accountBuyingPower ?? cashBuyingPower

                if context.account.shortingEnabled != true || context.asset.shortable != true {
                    issues.append(TradeValidationIssue(
                        kind: .sellExceedsPosition,
                        message: L10n.Trade.sellExceedsPosition(locale: locale)
                    ))
                } else if usesFractionalQuantity || usesNotional || shortQuantity.isFractional {
                    issues.append(TradeValidationIssue(
                        kind: .fractionalShortSaleUnsupported,
                        message: L10n.Trade.fractionalShortUnsupported(locale: locale)
                    ))
                } else {
                    let exceedsShortLimit = activeOrderLimits?.maxShortQuantity.map { shortQuantity > $0 } ?? false
                    let exceedsShortBuyingPower = {
                        guard let shortOrderValue = estimatedShortOrderValue(shortQuantity: shortQuantity),
                              let maxShortBuyingPower else {
                            return false
                        }
                        return shortOrderValue > maxShortBuyingPower
                    }()
                    if exceedsShortLimit || exceedsShortBuyingPower {
                        issues.append(TradeValidationIssue(
                            kind: .shortExceedsBuyingPower,
                            message: L10n.Trade.shortExceedsBuyingPower(locale: locale)
                        ))
                    }
                }
            }
        }

        if estimatedExecutionPrice == nil {
            warnings.append(L10n.Trade.executionPriceUnavailable(locale: locale))
        }

        return TradeValidationResult(issues: Self.unique(issues), warnings: Self.unique(warnings))
    }

    private var shortOrderReferencePrice: Decimal? {
        let validAsk = askPrice.flatMap { isReasonableQuote($0, relativeTo: lastPrice) ? $0 : nil }
        let askWithBuffer = (validAsk ?? lastPrice).map { $0 * Decimal(103) / Decimal(100) }

        if draft.orderType.requiresLimitPrice {
            let limitPrice = NumberParser.decimal(from: draft.limitPriceText)
            if let limitPrice, let askWithBuffer {
                return max(limitPrice, askWithBuffer)
            }
            return limitPrice ?? askWithBuffer ?? estimatedExecutionPrice
        }

        return askWithBuffer ?? estimatedExecutionPrice
    }

    private func estimatedShortOrderValue(shortQuantity: Decimal) -> Decimal? {
        guard shortQuantity > 0,
              let referencePrice = shortOrderReferencePrice,
              referencePrice > 0 else {
            return nil
        }

        return shortQuantity * referencePrice
    }

    func loadContext(app: AppModel, force: Bool = false) {
        updateLocale(app.appLanguage.locale)

        guard !normalizedSymbol.isEmpty else {
            context = nil
            stopPolling()
            return
        }

        bindContextPipeline(app: app)
        startQuoteStream(app: app)

        if contextSymbol == normalizedSymbol, !force, context != nil {
            return
        }

        message = nil
        contextErrorMessage = nil

        let symbol = normalizedSymbol
        contextSymbol = symbol
        let currentAssetSymbol = (context?.asset.symbol ?? optimisticAsset?.symbol)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if currentAssetSymbol != symbol {
            context = nil
            optimisticAccount = nil
            optimisticAsset = nil
            optimisticPosition = nil
            realtimeQuote = nil
            realtimeTrade = nil
            if draft.orderType.requiresLimitPrice {
                draft.limitPriceText = ""
            }
            draft.takeProfitPriceText = ""
            draft.stopLossPriceText = ""
        }

        isLoadingContext = true
        contextRequestSubject.onNext(TradeContextRequest(symbol: symbol, feed: feed, force: force))
    }

    func stopPolling() {
        contextDisposeBag = DisposeBag()
        isContextPipelineBound = false
        contextSymbol = nil
        quoteDisposeBag = DisposeBag()
        quoteSymbol = nil
        quoteFeed = nil
        realtimeQuote = nil
        realtimeTrade = nil
        quoteConnectionStatus = .disconnected
        isLoadingContext = false
    }

    private func bindContextPipeline(app: AppModel) {
        guard !isContextPipelineBound else {
            return
        }

        isContextPipelineBound = true
        contextRequestSubject
            .filter { !$0.symbol.isEmpty }
            .distinctUntilChanged { lhs, rhs in
                lhs.symbol == rhs.symbol
                    && lhs.feed == rhs.feed
                    && !lhs.force
                    && !rhs.force
            }
            .flatMapLatest { request in
                tradeContextLoadEvents(for: request, app: app)
            }
            .observe(on: MainScheduler.instance)
            .subscribe(onNext: { [weak self, weak app] event in
                guard let self, let app else { return }
                self.applyContextLoadEvent(event, app: app)
            })
            .disposed(by: contextDisposeBag)
    }

    private func applyContextLoadEvent(_ event: TradeContextLoadEvent, app: AppModel) {
        switch event {
        case .success(let symbol, let context):
            guard normalizedSymbol == symbol else {
                return
            }

            let previousCashBP = cashBuyingPower
            let previousSellQty = availableSellQuantity
            let previousFeed = feed
            feed = context.feed
            optimisticAccount = context.account
            optimisticAsset = context.asset
            optimisticPosition = context.position
            self.context = context
            if !canToggleMarginMode, isMarginEnabled {
                isMarginEnabled = false
            }
            if !canUseTakeProfitStopLoss, draft.takeProfitStopLossEnabled {
                draft.takeProfitStopLossEnabled = false
            }
            if previousCashBP != cashBuyingPower || previousSellQty != availableSellQuantity {
                activeQuickFillPercent = nil
            }
            if previousFeed != feed {
                startQuoteStream(app: app)
            }
            applySnapshotQuote(context.snapshot, symbol: symbol)
            if draft.orderType == .market,
               sizingMode == .notional,
               draft.notionalText.isEmpty,
               draft.quantityText.isEmpty,
               (context.asset.fractionable == false || (draft.side == .sell && availableSellQuantity <= 0)) {
                sizingMode = .shares
            }
            fillDefaultLimitPriceIfNeeded()
            isLoadingContext = false
            message = nil
            contextErrorMessage = nil
        case .snapshot(let symbol, let snapshot):
            guard normalizedSymbol == symbol else {
                return
            }

            let previousFeed = feed
            feed = snapshot.feed
            if let context {
                self.context = TradeContext(
                    account: context.account,
                    asset: context.asset,
                    position: context.position,
                    snapshot: snapshot.snapshot,
                    feed: snapshot.feed,
                    activeSession: snapshot.activeSession
                )
            }
            if previousFeed != feed {
                startQuoteStream(app: app)
            }
            applySnapshotQuote(snapshot.snapshot, symbol: symbol)
            fillDefaultLimitPriceIfNeeded()
        case .failure(let symbol, let error):
            guard normalizedSymbol == symbol else {
                return
            }

            self.message = nil
            contextErrorMessage = APIErrorDisplayMessage.message(for: error, locale: app.appLanguage.locale)
            isLoadingContext = false
        }
    }

    private func startQuoteStream(app: AppModel) {
        let symbol = normalizedSymbol
        let streamFeed = feed
        guard quoteSymbol != symbol || quoteFeed != streamFeed else {
            return
        }

        quoteDisposeBag = DisposeBag()
        realtimeQuote = nil
        realtimeTrade = nil
        quoteConnectionStatus = .connecting
        quoteSymbol = symbol
        quoteFeed = streamFeed

        do {
            let source = try app.streamTradeQuoteEvents(symbol: symbol, feed: streamFeed)
            tradeQuoteStreamUpdates(from: source, scheduler: quoteScheduler)
                .observe(on: MainScheduler.instance)
                .subscribe(onNext: { [weak self] update in
                    guard let self, self.normalizedSymbol == symbol else { return }
                    self.applyQuoteStreamUpdate(update)
                }, onError: { [weak self] error in
                    guard let self, self.normalizedSymbol == symbol else { return }
                    self.quoteConnectionStatus = .failed(error.localizedDescription)
                })
                .disposed(by: quoteDisposeBag)
        } catch {
            quoteConnectionStatus = .failed(error.localizedDescription)
        }
    }

    private func applySnapshotQuote(_ snapshot: AlpacaStockSnapshot?, symbol: String) {
        guard realtimeQuote == nil,
              let latestQuote = snapshot?.latestQuote else {
            return
        }

        realtimeQuote = AlpacaRealtimeQuote(
            symbol: symbol,
            askExchange: latestQuote.askExchange,
            askPrice: latestQuote.askPrice,
            askSize: latestQuote.askSize,
            bidExchange: latestQuote.bidExchange,
            bidPrice: latestQuote.bidPrice,
            bidSize: latestQuote.bidSize,
            conditions: latestQuote.conditions,
            timestamp: latestQuote.timestamp,
            tape: latestQuote.tape
        )
        fillDefaultLimitPriceIfNeeded()
    }

    private func applyQuoteStreamUpdate(_ update: TradeQuoteStreamUpdate) {
        switch update {
        case .connection(let status):
            if quoteConnectionStatus != status {
                quoteConnectionStatus = status
            }
        case .trade(let trade):
            if realtimeTrade != trade {
                realtimeTrade = trade
                fillDefaultLimitPriceIfNeeded()
            }
            if quoteConnectionStatus != .live {
                quoteConnectionStatus = .live
            }
        case .quote(let quote):
            if realtimeQuote != quote {
                realtimeQuote = quote
                fillDefaultLimitPriceIfNeeded()
            }
            if quoteConnectionStatus != .live {
                quoteConnectionStatus = .live
            }
        }
    }

    func setSizingMode(_ mode: TradeSizingMode, preserveValue: Bool = false) {
        if sizingMode == mode {
            return
        }

        message = nil
        activeQuickFillPercent = nil
        let previousNotional = estimatedNotional
        let previousQuantity = estimatedQuantity
        let hadInput = !activeInputText.isEmpty

        sizingMode = mode
        switch mode {
        case .shares:
            var nextDraft = draft
            nextDraft.notionalText = ""
            if preserveValue {
                if hadInput, let previousQuantity, previousQuantity > 0 {
                    let scale = (draft.side == .sell && availableSellQuantity <= 0) ? 0 : maxShareInputScale
                    var roundedQty = Self.rounded(previousQuantity, scale: scale, mode: .down)
                    if draft.side == .sell, availableSellQuantity > 0, roundedQty > availableSellQuantity {
                        roundedQty = Self.rounded(availableSellQuantity, scale: scale, mode: .down)
                    } else if draft.side == .buy,
                              let buyBP = effectiveBuyingPower,
                              let price = estimatedExecutionPrice,
                              price > 0 {
                        let maxShares = effectiveBuyMaxShares(buyingPower: buyBP, price: price)
                        if roundedQty > maxShares {
                            roundedQty = Self.rounded(maxShares, scale: scale, mode: .down)
                        }
                    }
                    nextDraft.quantityText = roundedQty > 0 ? Self.apiNumber(roundedQty, scale: scale, mode: .down) : ""
                } else {
                    nextDraft.quantityText = ""
                }
            }
            if draft != nextDraft {
                draft = nextDraft
            }
        case .notional:
            var nextDraft = draft
            nextDraft.quantityText = ""
            if preserveValue {
                if hadInput, let previousNotional, previousNotional > 0 {
                    var roundedNotional = Self.rounded(previousNotional, scale: 2, mode: .down)
                    if draft.side == .buy, let buyBP = effectiveBuyingPower {
                        let maxNotional = effectiveBuyMaxNotional(buyingPower: buyBP, price: buyQuickFillSharePrice)
                        if roundedNotional > maxNotional {
                            roundedNotional = Self.rounded(maxNotional, scale: 2, mode: .down)
                        }
                    } else if draft.side == .sell, availableSellQuantity > 0, availableSellMarketValue > 0 {
                        let maxNotional = Self.rounded(availableSellMarketValue, scale: 2, mode: .down)
                        if roundedNotional > maxNotional {
                            roundedNotional = maxNotional
                        }
                    }
                    nextDraft.notionalText = roundedNotional > 0 ? Self.apiNumber(roundedNotional, scale: 2, mode: .down) : ""
                } else {
                    nextDraft.notionalText = ""
                }
            }
            if draft != nextDraft {
                draft = nextDraft
            }
        }
    }

    func toggleSizingMode() {
        let nextMode: TradeSizingMode = sizingMode == .notional ? .shares : .notional
        if nextMode == .notional, !canUseNotionalSizing {
            return
        }
        setSizingMode(nextMode, preserveValue: true)
    }

    func setSimpleInputText(_ sanitizedText: String) {
        message = nil
        activeQuickFillPercent = nil

        switch sizingMode {
        case .shares:
            if draft.quantityText != sanitizedText || !draft.notionalText.isEmpty {
                var nextDraft = draft
                nextDraft.quantityText = sanitizedText
                nextDraft.notionalText = ""
                draft = nextDraft
            }
        case .notional:
            if draft.notionalText != sanitizedText || !draft.quantityText.isEmpty {
                var nextDraft = draft
                nextDraft.notionalText = sanitizedText
                nextDraft.quantityText = ""
                draft = nextDraft
            }
        }
    }

    func prepareMarketOrder() {
        message = nil
        activeQuickFillPercent = nil
        var nextDraft = draft
        nextDraft.orderType = .market
        nextDraft.timeInForce = .day
        // Keep the user's extended-hours choice across order type switches.
        nextDraft.limitPriceText = ""
        nextDraft.takeProfitStopLossEnabled = false
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func prepareLimitOrder() {
        message = nil
        activeQuickFillPercent = nil
        let previousNotional = Self.positiveSizeDecimal(from: draft.notionalText)
        let previousEstimatedQty = estimatedQuantity

        var nextDraft = draft
        nextDraft.orderType = .limit
        if NumberText.trimTrailingZeros(nextDraft.limitPriceText).isEmpty,
           let defaultPrice = defaultLimitReferencePrice {
            nextDraft.limitPriceText = Self.apiPriceNumber(defaultPrice)
        }

        let resolvedLimitPrice = NumberParser.decimal(from: nextDraft.limitPriceText).flatMap { $0 > 0 ? $0 : nil }
        if sizingMode == .notional {
            let scale = (draft.side == .sell && availableSellQuantity <= 0) ? 0 : maxShareInputScale
            let rawQty: Decimal?
            if let previousNotional, let resolvedLimitPrice, resolvedLimitPrice > 0 {
                rawQty = previousNotional / resolvedLimitPrice
            } else {
                rawQty = previousEstimatedQty
            }

            if let rawQty, rawQty > 0 {
                var roundedQty = Self.rounded(rawQty, scale: scale, mode: .down)
                if draft.side == .buy,
                   let buyBP = effectiveBuyingPower,
                   let resolvedLimitPrice,
                   resolvedLimitPrice > 0 {
                    let maxShares = effectiveBuyMaxShares(buyingPower: buyBP, price: resolvedLimitPrice)
                    if roundedQty > maxShares {
                        roundedQty = Self.rounded(maxShares, scale: scale, mode: .down)
                    }
                } else if draft.side == .sell, availableSellQuantity > 0, roundedQty > availableSellQuantity {
                    roundedQty = Self.rounded(availableSellQuantity, scale: scale, mode: .down)
                }
                nextDraft.quantityText = roundedQty > 0 ? Self.apiNumber(roundedQty, scale: scale, mode: .down) : ""
            } else {
                nextDraft.quantityText = ""
            }
            nextDraft.notionalText = ""
            sizingMode = .shares
        }
        if draft != nextDraft {
            draft = nextDraft
        }
        fillDefaultLimitPriceIfNeeded()
    }

    func setLimitPriceText(_ sanitizedText: String) {
        message = nil
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        if draft.limitPriceText != sanitizedText {
            draft.limitPriceText = sanitizedText
        }
    }

    func setLimitQuantityText(_ sanitizedText: String) {
        message = nil
        activeQuickFillPercent = nil
        if draft.quantityText != sanitizedText || !draft.notionalText.isEmpty {
            var nextDraft = draft
            nextDraft.quantityText = sanitizedText
            nextDraft.notionalText = ""
            draft = nextDraft
        }
    }

    func stepLimitPrice(steps: Int) {
        guard steps != 0 else { return }
        message = nil
        let current = NumberParser.decimal(from: draft.limitPriceText).flatMap { $0 > 0 ? $0 : nil }
            ?? defaultLimitReferencePrice
            ?? marketReferencePrice
        guard let base = current, base > 0 else { return }

        let tick: Decimal
        if base > 1 || (base == 1 && steps > 0) {
            tick = Decimal(string: "0.01")!
        } else if base == 1 && steps < 0 {
            tick = Decimal(string: "0.01")!
        } else {
            tick = Decimal(string: "0.0001")!
        }

        let minimumPrice = Decimal(string: "0.0001")!
        let next = max(minimumPrice, base + tick * Decimal(steps))
        let formatted = Self.apiPriceNumber(next)

        var nextDraft = draft
        nextDraft.orderType = .limit
        nextDraft.limitPriceText = formatted
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func setTimeInForce(_ timeInForce: TimeInForce) {
        message = nil
        var nextDraft = draft
        nextDraft.timeInForce = timeInForce
        if !(timeInForce == .day || timeInForce == .gtc) {
            nextDraft.extendedHours = false
        }
        if timeInForce != .day,
           let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText),
           qty.isFractional {
            let floored = Self.rounded(qty, scale: 0, mode: .down)
            nextDraft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
            activeQuickFillPercent = nil
        }
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func setTakeProfitStopLossEnabled(_ enabled: Bool) {
        let nextValue = enabled && canUseTakeProfitStopLoss
        guard draft.takeProfitStopLossEnabled != nextValue else {
            return
        }

        message = nil
        var nextDraft = draft
        nextDraft.takeProfitStopLossEnabled = nextValue
        if nextValue {
            nextDraft.extendedHours = false
            if !(nextDraft.timeInForce == .day || nextDraft.timeInForce == .gtc) {
                nextDraft.timeInForce = .day
            }
            if let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText), qty.isFractional {
                let floored = Self.rounded(qty, scale: 0, mode: .down)
                nextDraft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
                activeQuickFillPercent = nil
            }
        }
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func setTakeProfitPriceText(_ sanitizedText: String) {
        message = nil
        if draft.takeProfitPriceText != sanitizedText {
            draft.takeProfitPriceText = sanitizedText
        }
    }

    func setStopLossPriceText(_ sanitizedText: String) {
        message = nil
        if draft.stopLossPriceText != sanitizedText {
            draft.stopLossPriceText = sanitizedText
        }
    }

    func stepTakeProfitPrice(steps: Int) {
        guard steps != 0 else { return }
        message = nil
        let current = takeProfitPriceDecimal
            ?? limitPriceDecimal
            ?? defaultLimitReferencePrice
            ?? marketReferencePrice
        guard let base = current, base > 0 else { return }

        let next = Self.steppedPrice(from: base, steps: steps)
        let formatted = Self.apiPriceNumber(next)
        if draft.takeProfitPriceText != formatted {
            draft.takeProfitPriceText = formatted
        }
    }

    func stepStopLossPrice(steps: Int) {
        guard steps != 0 else { return }
        message = nil
        let current = stopLossPriceDecimal
            ?? limitPriceDecimal
            ?? defaultLimitReferencePrice
            ?? marketReferencePrice
        guard let base = current, base > 0 else { return }

        let next = Self.steppedPrice(from: base, steps: steps)
        let formatted = Self.apiPriceNumber(next)
        if draft.stopLossPriceText != formatted {
            draft.stopLossPriceText = formatted
        }
    }

    func applyTakeProfitPreset(percent: Decimal) {
        guard let target = targetTakeProfitPrice(forPresetPercent: percent) else { return }
        message = nil
        let formatted = Self.apiPriceNumber(target)
        if draft.takeProfitPriceText != formatted {
            draft.takeProfitPriceText = formatted
        }
    }

    func applyStopLossPreset(percent: Decimal) {
        guard let target = targetStopLossPrice(forPresetPercent: percent) else { return }
        message = nil
        let formatted = Self.apiPriceNumber(target)
        if draft.stopLossPriceText != formatted {
            draft.stopLossPriceText = formatted
        }
    }

    func isTakeProfitPresetSelected(_ percent: Decimal) -> Bool {
        guard let target = targetTakeProfitPrice(forPresetPercent: percent),
              let current = takeProfitPriceDecimal else {
            return false
        }
        return current == target
    }

    func isStopLossPresetSelected(_ percent: Decimal) -> Bool {
        guard let target = targetStopLossPrice(forPresetPercent: percent),
              let current = stopLossPriceDecimal else {
            return false
        }
        return current == target
    }

    private func targetTakeProfitPrice(forPresetPercent percent: Decimal) -> Decimal? {
        guard percent > 0,
              let base = limitPriceDecimal ?? defaultLimitReferencePrice ?? marketReferencePrice,
              base > 0 else {
            return nil
        }

        let minimumPrice = Decimal(string: "0.0001")!
        switch draft.side {
        case .buy:
            let raw = base * (1 + percent)
            let scale = raw >= 1 ? 2 : 4
            let rounded = Self.rounded(raw, scale: scale, mode: .up)
            return rounded > base ? rounded : Self.steppedPrice(from: base, steps: 1)
        case .sell:
            let raw = max(minimumPrice, base * (1 - percent))
            let scale = raw >= 1 ? 2 : 4
            let rounded = Self.rounded(raw, scale: scale, mode: .down)
            return rounded < base ? max(minimumPrice, rounded) : Self.steppedPrice(from: base, steps: -1)
        }
    }

    private func targetStopLossPrice(forPresetPercent percent: Decimal) -> Decimal? {
        guard percent > 0,
              let base = limitPriceDecimal ?? defaultLimitReferencePrice ?? marketReferencePrice,
              base > 0 else {
            return nil
        }

        let minimumPrice = Decimal(string: "0.0001")!
        switch draft.side {
        case .buy:
            let raw = max(minimumPrice, base * (1 - percent))
            let scale = raw >= 1 ? 2 : 4
            let rounded = Self.rounded(raw, scale: scale, mode: .down)
            return rounded < base ? max(minimumPrice, rounded) : Self.steppedPrice(from: base, steps: -1)
        case .sell:
            let raw = base * (1 + percent)
            let scale = raw >= 1 ? 2 : 4
            let rounded = Self.rounded(raw, scale: scale, mode: .up)
            return rounded > base ? rounded : Self.steppedPrice(from: base, steps: 1)
        }
    }

    private static func steppedPrice(from base: Decimal, steps: Int) -> Decimal {
        let tick: Decimal
        if base > 1 || (base == 1 && steps > 0) {
            tick = Decimal(string: "0.01")!
        } else if base == 1 && steps < 0 {
            tick = Decimal(string: "0.01")!
        } else {
            tick = Decimal(string: "0.0001")!
        }

        let minimumPrice = Decimal(string: "0.0001")!
        return max(minimumPrice, base + tick * Decimal(steps))
    }

    func setExtendedHours(_ enabled: Bool) {
        if enabled, draft.takeProfitStopLossEnabled {
            return
        }
        message = nil
        activeQuickFillPercent = nil
        var nextDraft = draft
        nextDraft.extendedHours = enabled
        if enabled {
            if nextDraft.orderType == .market {
                nextDraft.timeInForce = .day
            } else if !(nextDraft.timeInForce == .day || nextDraft.timeInForce == .gtc) {
                nextDraft.timeInForce = .day
            }
            if !assetSupportsExtendedHoursFractionalShares {
                if sizingMode == .notional {
                    sizingMode = .shares
                    nextDraft.notionalText = ""
                }
                if let qty = Self.positiveSizeDecimal(from: nextDraft.quantityText), qty.isFractional {
                    let floored = Self.rounded(qty, scale: 0, mode: .down)
                    nextDraft.quantityText = floored > 0 ? Self.apiNumber(floored, scale: 0, mode: .down) : ""
                }
            }
        }
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func normalizeForOrderType(_ orderType: OrderType) {
        var nextDraft = draft
        if !orderType.requiresLimitPrice {
            nextDraft.limitPriceText = ""
            nextDraft.takeProfitStopLossEnabled = false
        }
        if draft != nextDraft {
            draft = nextDraft
        }
        if orderType.requiresLimitPrice {
            fillDefaultLimitPriceIfNeeded()
        }
    }

    func normalizeForTimeInForce(_ timeInForce: TimeInForce) {
        if !(timeInForce == .day || timeInForce == .gtc), draft.extendedHours {
            draft.extendedHours = false
        }
    }

    func fillLimitFromBid() {
        guard let bidPrice else { return }
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        var nextDraft = draft
        nextDraft.orderType = .limit
        nextDraft.limitPriceText = Self.apiPriceNumber(bidPrice)
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func fillLimitFromAsk() {
        guard let askPrice else { return }
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        var nextDraft = draft
        nextDraft.orderType = .limit
        nextDraft.limitPriceText = Self.apiPriceNumber(askPrice)
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func fillLimitFromMid() {
        guard let referencePrice = defaultLimitReferencePrice else { return }
        if draft.side == .buy {
            activeQuickFillPercent = nil
        }
        var nextDraft = draft
        nextDraft.orderType = .limit
        nextDraft.limitPriceText = Self.apiPriceNumber(referencePrice)
        if draft != nextDraft {
            draft = nextDraft
        }
    }

    func fillDefaultLimitPriceIfNeeded() {
        guard draft.orderType.requiresLimitPrice,
              NumberText.trimTrailingZeros(draft.limitPriceText).isEmpty,
              let price = defaultLimitReferencePrice else {
            return
        }

        let priceText = Self.apiPriceNumber(price)
        if draft.limitPriceText != priceText {
            draft.limitPriceText = priceText
        }
    }

    func fillQuickAmount(percent: Decimal) {
        guard quickFillAvailable else {
            activeQuickFillPercent = nil
            return
        }
        message = nil
        let didFill: Bool
        switch sizingMode {
        case .shares:
            didFill = fillQuantity(percent: percent)
        case .notional:
            didFill = fillNotional(percent: percent)
        }
        activeQuickFillPercent = didFill ? percent : nil
    }

    @discardableResult
    func fillQuantity(percent: Decimal) -> Bool {
        let clampedPercent = min(max(percent, 0), 1)
        let rawQuantity: Decimal
        let scale: Int

        switch draft.side {
        case .buy:
            guard let buyBP = effectiveBuyingPower,
                  buyBP > 0,
                  let price = buyQuickFillSharePrice,
                  price > 0 else {
                return false
            }
            scale = maxShareInputScale
            rawQuantity = effectiveBuyMaxShares(buyingPower: buyBP, price: price) * clampedPercent
        case .sell:
            if availableSellQuantity > 0 {
                if clampedPercent >= 1, canLiquidateFractionalPositionOnSellMax {
                    scale = 6
                    rawQuantity = availableSellQuantity
                } else {
                    scale = maxShareInputScale
                    rawQuantity = clampedPercent >= 1 ? availableSellQuantity : (availableSellQuantity * clampedPercent)
                }
            } else if isShortSellModeActive,
                      let base = sellQuickFillQuantityBase,
                      base > 0 {
                scale = 0
                rawQuantity = base * clampedPercent
            } else {
                return false
            }
        }

        var floored = Self.rounded(rawQuantity, scale: scale, mode: .down)
        if draft.side == .buy,
           let buyBP = effectiveBuyingPower,
           let price = buyQuickFillSharePrice,
           price > 0,
           floored * price > buyBP {
            let step = Self.decimalStep(scale: scale)
            floored = max(floored - step, 0)
        } else if draft.side == .sell, availableSellQuantity > 0, floored > availableSellQuantity {
            floored = Self.rounded(availableSellQuantity, scale: scale, mode: .down)
        }

        guard floored > 0 else {
            return false
        }

        sizingMode = .shares
        var nextDraft = draft
        nextDraft.notionalText = ""
        nextDraft.quantityText = Self.apiNumber(floored, scale: scale, mode: .down)
        if draft != nextDraft {
            draft = nextDraft
        }
        return true
    }

    @discardableResult
    func fillNotional(percent: Decimal) -> Bool {
        guard canUseNotionalSizing else {
            return fillQuantity(percent: percent)
        }

        let clampedPercent = min(max(percent, 0), 1)
        if draft.side == .sell, clampedPercent >= 1 {
            // Sell Max always liquidates the exact available share holding to avoid tick drift, dust, or oversell.
            return fillQuantity(percent: 1)
        }

        let base: Decimal?
        switch draft.side {
        case .buy:
            base = effectiveBuyingPower.map { effectiveBuyMaxNotional(buyingPower: $0, price: buyQuickFillSharePrice) }
        case .sell:
            base = sellQuickFillNotionalBase
        }

        guard let base, base > 0 else { return false }
        var floored = Self.rounded(base * clampedPercent, scale: 2, mode: .down)
        if draft.side == .buy, let buyBP = effectiveBuyingPower {
            let maxNotional = effectiveBuyMaxNotional(buyingPower: buyBP, price: buyQuickFillSharePrice)
            if floored > maxNotional {
                floored = Self.rounded(maxNotional, scale: 2, mode: .down)
            }
        } else if draft.side == .sell,
                  availableSellQuantity > 0,
                  let price = estimatedExecutionPrice,
                  price > 0 {
            let maxNotional = Self.rounded(availableSellQuantity * price, scale: 2, mode: .down)
            if floored > maxNotional {
                floored = maxNotional
            }
        }

        guard floored >= Self.minimumNotionalOrderAmount else {
            return false
        }

        sizingMode = .notional
        var nextDraft = draft
        nextDraft.quantityText = ""
        nextDraft.notionalText = Self.apiNumber(floored, scale: 2, mode: .down)
        if draft != nextDraft {
            draft = nextDraft
        }
        return true
    }

    func submit(
        _ orderDraft: OrderDraft,
        submissionOrder: OrderDraft? = nil,
        clientOrderID: String?,
        confirmedEnvironment: TradeEnvironment,
        app: AppModel
    ) async -> TradeSubmitResult {
        updateLocale(app.appLanguage.locale)

        guard !isSubmitting else {
            return .failure(L10n.Trade.simpleSubmitting(locale: locale))
        }

        if draft != orderDraft {
            draft = orderDraft
        }

        let currentValidation = validation
        guard currentValidation.canSubmit else {
            let errorMessage = currentValidation.errors.first ?? L10n.Trade.simpleOrderUnavailable(locale: locale)
            message = errorMessage
            return .failure(errorMessage)
        }

        let wireDraft = submissionOrder ?? resolvedSubmissionDraft(for: orderDraft)

        isSubmitting = true
        defer { isSubmitting = false }

        let result = await app.submit(wireDraft, clientOrderID: clientOrderID, confirmedEnvironment: confirmedEnvironment)
        switch result {
        case .success(let order):
            submittedOrder = order
            message = L10n.Trade.orderSubmitted(locale: locale)
            invalidateOrderLimits(refresh: true)
            loadContext(app: app, force: true)
            return .success(order)
        case .failure(let errorMessage):
            return .failure(errorMessage)
        }
    }

    static func protectiveMarketLimitPrice(referencePrice: Decimal?, side: OrderSide) -> Decimal? {
        guard let referencePrice, referencePrice > 0 else {
            return nil
        }

        let minimumPrice = Decimal(string: "0.0001")!
        switch side {
        case .buy:
            let raw = referencePrice * marketBuySharesCollar
            let scale = raw >= 1 ? 2 : 4
            return max(minimumPrice, rounded(raw, scale: scale, mode: .up))
        case .sell:
            let raw = referencePrice * marketSellCollar
            let scale = raw >= 1 ? 2 : 4
            return max(minimumPrice, rounded(raw, scale: scale, mode: .down))
        }
    }

    private static func positivePriceDecimal(_ value: Double?) -> Decimal? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return Decimal(string: String(value), locale: NumberParser.apiLocale)
    }

    private func isReasonableQuote(_ quotePrice: Decimal, relativeTo reference: Decimal?) -> Bool {
        guard quotePrice > 0 else { return false }
        guard let reference, reference > 0 else { return true }
        // A coherent two-sided book can move well beyond the last print after a gap.
        let quoteTime = AlpacaDateParser.date(realtimeQuote?.timestamp ?? context?.snapshot?.latestQuote?.timestamp)
        let tradeTime = AlpacaDateParser.date(realtimeTrade?.timestamp ?? context?.snapshot?.latestTrade?.timestamp)
        let quotePredatesTrade = quoteTime.flatMap { quote in tradeTime.map { quote < $0 } } ?? false
        if !quotePredatesTrade, let bid = bidPrice, let ask = askPrice,
           bid <= ask, ask - bid <= bid * Decimal(5) / 100 {
            return true
        }
        let lowerBound = reference * Decimal(85) / Decimal(100)
        let upperBound = reference * Decimal(115) / Decimal(100)
        return quotePrice >= lowerBound && quotePrice <= upperBound
    }

    private static func rounded(
        _ value: Decimal,
        scale: Int,
        mode: NSDecimalNumber.RoundingMode
    ) -> Decimal {
        var mutable = value
        var result = Decimal()
        NSDecimalRound(&result, &mutable, scale, mode)
        return result
    }

    private static func decimalStep(scale: Int) -> Decimal {
        guard scale > 0 else { return 1 }
        return Decimal(sign: .plus, exponent: -scale, significand: 1)
    }

    private static func apiNumber(
        _ value: Decimal,
        scale: Int,
        mode: NSDecimalNumber.RoundingMode = .plain
    ) -> String {
        let result = rounded(value, scale: scale, mode: mode)
        return NumberText.trimTrailingZeros(NSDecimalNumber(decimal: result).stringValue)
    }

    private static func apiPriceNumber(_ value: Decimal) -> String {
        apiNumber(value, scale: value >= 1 ? 2 : 4, mode: .plain)
    }

    private static func positiveSizeDecimal(from text: String) -> Decimal? {
        NumberParser.decimal(from: OrderDraft.normalizedSizeText(text))
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private static func unique(_ values: [TradeValidationIssue]) -> [TradeValidationIssue] {
        var seen = Set<String>()
        return values.filter { seen.insert("\($0.kind)-\($0.message)").inserted }
    }
}

private final class TradeContextLoadObserverBox: @unchecked Sendable {
    private let observer: AnyObserver<TradeContextLoadEvent>

    init(_ observer: AnyObserver<TradeContextLoadEvent>) {
        self.observer = observer
    }

    @MainActor
    func onNext(_ event: TradeContextLoadEvent) {
        observer.onNext(event)
    }
}

private func tradeContextLoadEvents(
    for request: TradeContextRequest,
    app: AppModel
) -> Observable<TradeContextLoadEvent> {
    Observable.create { observer in
        let observerBox = TradeContextLoadObserverBox(observer)
        let task = Task { @MainActor [app, request, observerBox] in
            do {
                async let snapshotRequest: AlpacaResolvedStockSnapshot? = try? app.fetchTradeSnapshot(
                    symbol: request.symbol,
                    feed: request.feed
                )
                let context = try await app.fetchTradeCoreContext(symbol: request.symbol, feed: request.feed)
                try Task.checkCancellation()
                observerBox.onNext(.success(symbol: request.symbol, context: context))

                if let snapshot = await snapshotRequest {
                    try Task.checkCancellation()
                    observerBox.onNext(.snapshot(symbol: request.symbol, snapshot: snapshot))
                }
            } catch where error.isRequestCancellation {
                return
            } catch {
                guard !Task.isCancelled else {
                    return
                }

                observerBox.onNext(.failure(symbol: request.symbol, error: error))
            }
        }

        return Disposables.create {
            task.cancel()
        }
    }
}

private func tradeQuoteStreamUpdates(
    from source: Observable<AssetRealtimeEvent>,
    scheduler: SerialDispatchQueueScheduler
) -> Observable<TradeQuoteStreamUpdate> {
    let shared = source
        .observe(on: scheduler)
        .share(replay: 0, scope: .whileConnected)

    let connectionUpdates = shared
        .compactMap { event -> AssetRealtimeConnectionStatus? in
            if case .connection(let status) = event {
                return status
            }
            return nil
        }
        .distinctUntilChanged()
        .map(TradeQuoteStreamUpdate.connection)

    let quoteUpdates = shared
        .compactMap { event -> TradeQuoteStreamUpdate? in
            if case .quote(let quote) = event {
                return .quote(quote)
            }
            return nil
        }
        .throttle(.milliseconds(120), latest: true, scheduler: scheduler)

    let tradeUpdates = shared
        .compactMap { event -> TradeQuoteStreamUpdate? in
            if case .trade(let trade) = event {
                return .trade(trade)
            }
            return nil
        }
        .throttle(.milliseconds(120), latest: true, scheduler: scheduler)

    return Observable.merge(connectionUpdates, quoteUpdates, tradeUpdates)
}

extension Decimal {
    var isFractional: Bool {
        var magnitude = self < 0 ? -self : self
        var truncated = Decimal()
        NSDecimalRound(&truncated, &magnitude, 0, .down)
        return truncated != magnitude
    }
}

private extension OrderDraftError {
    var tradeValidationIssueKind: TradeValidationIssueKind {
        switch self {
        case .missingSize:
            .missingInput
        case .missingTakeProfitOrStopLoss:
            .missingTakeProfitOrStopLoss
        case .invalidTakeProfitPrice,
             .invalidTakeProfitPriceIncrement,
             .takeProfitMustBeAboveLimitPrice,
             .takeProfitMustBeBelowLimitPrice,
             .invalidStopLossPrice,
             .invalidStopLossPriceIncrement,
             .stopLossMustBeBelowLimitPrice,
             .stopLossMustBeAboveLimitPrice:
            .invalidTakeProfitStopLoss
        default:
            .generic
        }
    }
}

private extension String {
    var displayAssetName: String {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = " Common Stock"

        guard value.range(of: suffix, options: [.caseInsensitive, .anchored, .backwards]) != nil else {
            return value
        }

        return String(value.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One question to the broker about order size: symbol, side and the price it would trade at.
struct TradeOrderLimitsRequest: Hashable, Sendable {
    let symbol: String
    let side: OrderSide
    let price: Decimal
}
