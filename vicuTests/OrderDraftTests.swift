import XCTest
@testable import vicu

final class OrderDraftTests: XCTestCase {

    func testValidMarketBuyWithQuantity() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.orderType = .market
        draft.timeInForce = .day
        draft.quantityText = "10"

        let payload = try draft.requestPayload()

        XCTAssertEqual(payload.symbol, "AAPL")
        XCTAssertEqual(payload.qty, "10")
        XCTAssertNil(payload.notional)
        XCTAssertEqual(payload.side, "buy")
        XCTAssertEqual(payload.type, "market")
        XCTAssertEqual(payload.time_in_force, "day")
        XCTAssertNil(payload.limit_price)
        XCTAssertNil(payload.extended_hours)
    }

    func testValidMarketSellWithNotionalDayOnly() throws {
        var draft = OrderDraft()
        draft.symbol = "MSFT"
        draft.side = .sell
        draft.orderType = .market
        draft.timeInForce = .day
        draft.notionalText = "500.00"

        let payload = try draft.requestPayload()

        XCTAssertEqual(payload.symbol, "MSFT")
        XCTAssertNil(payload.qty)
        XCTAssertEqual(payload.notional, "500")
        XCTAssertEqual(payload.side, "sell")
    }

    func testValidLimitOrderWithQuantityAndLimitPrice() throws {
        var draft = OrderDraft()
        draft.symbol = "GOOG"
        draft.orderType = .limit
        draft.timeInForce = .gtc
        draft.quantityText = "5"
        draft.limitPriceText = "150.50"

        let payload = try draft.requestPayload()

        XCTAssertEqual(payload.type, "limit")
        XCTAssertEqual(payload.qty, "5")
        XCTAssertEqual(payload.limit_price, "150.5")
        XCTAssertEqual(payload.time_in_force, "gtc")
        XCTAssertNil(payload.order_class)
        XCTAssertNil(payload.take_profit)
        XCTAssertNil(payload.stop_loss)
    }

    func testValidLimitBuyBracketOrderPayload() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.orderType = .limit
        draft.timeInForce = .gtc
        draft.quantityText = "10"
        draft.limitPriceText = "200.00"
        draft.takeProfitStopLossEnabled = true
        draft.takeProfitPriceText = "220.00"
        draft.stopLossPriceText = "190.00"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.order_class, "bracket")
        XCTAssertEqual(payload.take_profit, AlpacaTakeProfitRequest(limit_price: "220"))
        XCTAssertEqual(payload.stop_loss, AlpacaStopLossRequest(stop_price: "190", limit_price: nil))
        XCTAssertNil(payload.extended_hours)
    }

    func testValidLimitBuyOTOTakeProfitOnlyPayload() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "5"
        draft.limitPriceText = "200"
        draft.takeProfitStopLossEnabled = true
        draft.takeProfitPriceText = "215.50"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.order_class, "oto")
        XCTAssertEqual(payload.take_profit, AlpacaTakeProfitRequest(limit_price: "215.5"))
        XCTAssertNil(payload.stop_loss)
    }

    func testValidLimitBuyOTOStopLossOnlyPayload() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "5"
        draft.limitPriceText = "200"
        draft.takeProfitStopLossEnabled = true
        draft.stopLossPriceText = "192.25"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.order_class, "oto")
        XCTAssertNil(payload.take_profit)
        XCTAssertEqual(payload.stop_loss, AlpacaStopLossRequest(stop_price: "192.25", limit_price: nil))
    }

    func testValidLimitShortSellBracketOrderPayload() throws {
        var draft = OrderDraft()
        draft.symbol = "NVDA"
        draft.side = .sell
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "120"
        draft.takeProfitStopLossEnabled = true
        draft.takeProfitPriceText = "108"
        draft.stopLossPriceText = "126"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.order_class, "bracket")
        XCTAssertEqual(payload.take_profit, AlpacaTakeProfitRequest(limit_price: "108"))
        XCTAssertEqual(payload.stop_loss, AlpacaStopLossRequest(stop_price: "126", limit_price: nil))
    }

    func testLimitTakeProfitStopLossValidationErrors() {
        var base = OrderDraft()
        base.symbol = "AAPL"
        base.side = .buy
        base.orderType = .limit
        base.timeInForce = .day
        base.quantityText = "10"
        base.limitPriceText = "200"
        base.takeProfitStopLossEnabled = true

        // Missing both TP and SL
        XCTAssertThrowsError(try base.requestPayload()) { error in
            guard case OrderDraftError.missingTakeProfitOrStopLoss = error else {
                return XCTFail("Expected missingTakeProfitOrStopLoss, got \(error)")
            }
        }

        // Buy TP must be strictly above limit
        var badBuyTP = base
        badBuyTP.takeProfitPriceText = "200"
        XCTAssertThrowsError(try badBuyTP.requestPayload()) { error in
            guard case OrderDraftError.takeProfitMustBeAboveLimitPrice = error else {
                return XCTFail("Expected takeProfitMustBeAboveLimitPrice, got \(error)")
            }
        }

        // Buy SL must be strictly below limit
        var badBuySL = base
        badBuySL.stopLossPriceText = "205"
        XCTAssertThrowsError(try badBuySL.requestPayload()) { error in
            guard case OrderDraftError.stopLossMustBeBelowLimitPrice = error else {
                return XCTFail("Expected stopLossMustBeBelowLimitPrice, got \(error)")
            }
        }

        // Extended hours incompatible
        var extendedDraft = base
        extendedDraft.extendedHours = true
        extendedDraft.takeProfitPriceText = "210"
        XCTAssertThrowsError(try extendedDraft.requestPayload()) { error in
            guard case OrderDraftError.takeProfitStopLossIncompatibleWithExtendedHours = error else {
                return XCTFail("Expected takeProfitStopLossIncompatibleWithExtendedHours, got \(error)")
            }
        }

        // Whole shares required
        var fractionalDraft = base
        fractionalDraft.quantityText = "2.5"
        fractionalDraft.takeProfitPriceText = "210"
        XCTAssertThrowsError(try fractionalDraft.requestPayload()) { error in
            guard case OrderDraftError.takeProfitStopLossRequiresWholeShares = error else {
                return XCTFail("Expected takeProfitStopLossRequiresWholeShares, got \(error)")
            }
        }
    }

    func testExtendedHoursRequiresLimitOrder() throws {
        var draft = OrderDraft()
        draft.symbol = "TSLA"
        draft.orderType = .market
        draft.timeInForce = .day
        draft.quantityText = "3"
        draft.extendedHours = true

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.extendedHoursRequiresLimitDayOrGTC = error else {
                XCTFail("Expected extendedHoursRequiresLimitDayOrGTC, got \(error)")
                return
            }
        }
    }

    func testExtendedHoursWithLimitDayIsValid() throws {
        var draft = OrderDraft()
        draft.symbol = "TSLA"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "3"
        draft.limitPriceText = "200"
        draft.extendedHours = true

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.extended_hours, true)
    }

    func testMissingSymbolThrows() {
        var draft = OrderDraft()
        draft.symbol = "   "
        draft.quantityText = "10"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.missingSymbol = error else {
                XCTFail("Expected missingSymbol, got \(error)")
                return
            }
        }
    }

    func testMissingSizeThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = ""
        draft.notionalText = ""

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.missingSize = error else {
                XCTFail("Expected missingSize, got \(error)")
                return
            }
        }
    }

    func testConflictingSizeThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "10"
        draft.notionalText = "500"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.conflictingSize = error else {
                XCTFail("Expected conflictingSize, got \(error)")
                return
            }
        }
    }

    func testZeroQuantityIsTreatedAsMissing() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "0"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.missingSize = error else {
                XCTFail("Expected missingSize for zero quantity, got \(error)")
                return
            }
        }
    }

    func testNegativeQuantityThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "-5"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidQuantity = error else {
                XCTFail("Expected invalidQuantity, got \(error)")
                return
            }
        }
    }

    func testQuantityWithMoreThanSixDecimalPlacesThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "1.1234567"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidQuantityFormat = error else {
                XCTFail("Expected invalidQuantityFormat, got \(error)")
                return
            }
        }
    }

    func testNotionalWithGTCThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .market
        draft.timeInForce = .gtc
        draft.notionalText = "1000"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.notionalRequiresDay = error else {
                XCTFail("Expected notionalRequiresDay, got \(error)")
                return
            }
        }
    }

    func testLimitOrderWithoutLimitPriceThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = ""

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.missingLimitPrice = error else {
                XCTFail("Expected missingLimitPrice, got \(error)")
                return
            }
        }
    }

    func testNegativeLimitPriceThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "-50"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidLimitPrice = error else {
                XCTFail("Expected invalidLimitPrice, got \(error)")
                return
            }
        }
    }

    func testLimitPriceOverOneDollarWithMoreThanTwoDecimalsThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "150.123"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidLimitPriceIncrement = error else {
                XCTFail("Expected invalidLimitPriceIncrement, got \(error)")
                return
            }
        }
    }

    func testLimitPriceUnderOneDollarAllowsFourDecimals() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "0.1234"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.limit_price, "0.1234")
    }

    func testLimitPriceUnderOneDollarWithFiveDecimalsThrows() {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.orderType = .limit
        draft.timeInForce = .day
        draft.quantityText = "10"
        draft.limitPriceText = "0.12345"

        XCTAssertThrowsError(try draft.requestPayload()) { error in
            guard case OrderDraftError.invalidLimitPriceIncrement = error else {
                XCTFail("Expected invalidLimitPriceIncrement, got \(error)")
                return
            }
        }
    }

    func testSymbolNormalizationUppercasesAndTrims() throws {
        var draft = OrderDraft()
        draft.symbol = "  aapl  "
        draft.quantityText = "10"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.symbol, "AAPL")
    }

    func testQuantityTrailingZerosAreTrimmed() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "10.0000"

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.qty, "10")
    }

    func testClientOrderIDIsPropagatedWhenProvided() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "10"

        let payload = try draft.requestPayload(clientOrderID: "abc-123")
        XCTAssertEqual(payload.client_order_id, "abc-123")
    }

    func testClientOrderIDNilWhenNotProvided() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.quantityText = "10"

        let payload = try draft.requestPayload()
        XCTAssertNil(payload.client_order_id)
    }

    func testPositionIntentIsPropagated() throws {
        var draft = OrderDraft()
        draft.symbol = "AAPL"
        draft.side = .buy
        draft.quantityText = "10"
        draft.positionIntent = .buyToOpen

        let payload = try draft.requestPayload()
        XCTAssertEqual(payload.position_intent, "buy_to_open")
    }

    func testNormalizedSizeTextTrimsTrailingZeros() {
        XCTAssertEqual(OrderDraft.normalizedSizeText("10.000"), "10")
        XCTAssertEqual(OrderDraft.normalizedSizeText("0.0"), "")
        XCTAssertEqual(OrderDraft.normalizedSizeText("1.50"), "1.5")
        XCTAssertEqual(OrderDraft.normalizedSizeText("100"), "100")
    }

    func testOrderTypeRequiresLimitPrice() {
        XCTAssertTrue(OrderType.limit.requiresLimitPrice)
        XCTAssertFalse(OrderType.market.requiresLimitPrice)
    }

    func testOrderPositionIntentSideMapping() {
        XCTAssertEqual(OrderPositionIntent.buyToOpen.side, .buy)
        XCTAssertEqual(OrderPositionIntent.buyToClose.side, .buy)
        XCTAssertEqual(OrderPositionIntent.sellToOpen.side, .sell)
        XCTAssertEqual(OrderPositionIntent.sellToClose.side, .sell)
    }
}

@MainActor
final class TradeStoreEstimationTests: XCTestCase {

    private func makeAccount(
        buyingPower: String = "1000.00",
        cash: String? = nil,
        nonMarginableBuyingPower: String? = nil,
        optionsBuyingPower: String? = nil,
        shortingEnabled: Bool = true
    ) -> AlpacaAccount {
        let resolvedCash = cash ?? buyingPower
        let resolvedNonMarginable = nonMarginableBuyingPower ?? resolvedCash
        return AlpacaAccount(
            id: "acct-1",
            accountNumber: "123456",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: buyingPower,
            regtBuyingPower: nil,
            daytradingBuyingPower: nil,
            effectiveBuyingPower: nil,
            nonMarginableBuyingPower: resolvedNonMarginable,
            optionsBuyingPower: optionsBuyingPower,
            bodDtbp: nil,
            cash: resolvedCash,
            accruedFees: nil,
            portfolioValue: buyingPower,
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "2",
            shortingEnabled: shortingEnabled,
            equity: buyingPower,
            lastEquity: buyingPower,
            longMarketValue: nil,
            shortMarketValue: nil,
            positionMarketValue: nil,
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: nil,
            optionsTradingLevel: nil,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
    }

    private func makeAsset(
        symbol: String = "AAPL",
        fractionable: Bool = true,
        marginable: Bool = true,
        shortable: Bool = true
    ) -> AlpacaAsset {
        AlpacaAsset(
            id: "asset-1",
            assetClass: "us_equity",
            exchange: "NASDAQ",
            symbol: symbol,
            name: "\(symbol) Inc.",
            status: "active",
            tradable: true,
            marginable: marginable,
            maintenanceMarginRequirement: nil,
            marginRequirementLong: nil,
            marginRequirementShort: nil,
            shortable: shortable,
            easyToBorrow: true,
            borrowStatus: nil,
            fractionable: fractionable,
            attributes: nil
        )
    }

    private func makePosition(
        symbol: String = "AAPL",
        quantity: String,
        quantityAvailable: String? = nil,
        marketValue: String = "1500.00",
        currentPrice: String? = "150.00"
    ) -> Holding {
        Holding(
            assetID: "asset-1",
            symbol: symbol,
            exchange: "NASDAQ",
            assetClass: "us_equity",
            assetMarginable: true,
            quantity: quantity,
            quantityAvailable: quantityAvailable,
            averageEntryPrice: "140.00",
            side: "long",
            marketValue: marketValue,
            costBasis: "1400.00",
            unrealizedPL: "100.00",
            unrealizedPLPC: "0.07",
            unrealizedIntradayPL: "10.00",
            unrealizedIntradayPLPC: "0.01",
            currentPrice: currentPrice,
            lastDayPrice: "149.00",
            changeToday: "0.01"
        )
    }

    private func makeQuote(bid: Double?, ask: Double?) -> AlpacaRealtimeQuote {
        AlpacaRealtimeQuote(
            symbol: "AAPL",
            askExchange: "V",
            askPrice: ask,
            askSize: 100,
            bidExchange: "V",
            bidPrice: bid,
            bidSize: 100,
            conditions: nil,
            timestamp: nil,
            tape: "C"
        )
    }

    private func makeTrade(price: Double) -> AlpacaRealtimeTrade {
        AlpacaRealtimeTrade(
            symbol: "AAPL",
            price: price,
            size: 10,
            exchange: "V",
            timestamp: nil,
            conditions: nil,
            tape: "C"
        )
    }

    func testZeroAndStubAskQuoteFallsBackToLastTradePrice() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(),
            latestQuote: makeQuote(bid: 0.0, ask: 0.0),
            latestTrade: makeTrade(price: 225.40)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        XCTAssertEqual(store.estimatedExecutionPrice, Decimal(string: "225.4"))
        XCTAssertEqual(store.estimatedExecutionPriceSource, .last)

        // Extreme IEX stub ask quote ($199,999.99) should also fall back to last trade
        store.realtimeQuote = makeQuote(bid: 0.01, ask: 199999.99)
        XCTAssertEqual(store.estimatedExecutionPrice, Decimal(string: "225.4"))
        XCTAssertEqual(store.estimatedExecutionPriceSource, .last)
    }

    func testOptionContractPastePreservesLastValidQuantity() throws {
        let store = OptionTradeStore(contractSymbol: "NVDA261218C00140000", initialIntent: .buyToOpen, initialSnapshotModel: nil)
        store.setLimitPriceText("4")
        store.setContractsText("1.5")
        XCTAssertThrowsError(try store.draft.requestPayload())
        store.setContractsText("2")
        for invalid in ["1.5", "-3", "2e4", "1,000", "12345678901234567890"] {
            store.setContractsText(invalid)
            XCTAssertEqual(try store.draft.requestPayload().qty, "2")
        }
        store.setContractsText("")
        XCTAssertThrowsError(try store.draft.requestPayload())
    }

    func testPayoffPreviewIsOnlyShownForOpeningIntents() {
        for intent in [OrderPositionIntent.buyToOpen, .sellToOpen, .buyToClose, .sellToClose] {
            let store = OptionTradeStore(contractSymbol: "NVDA261218C00140000", initialIntent: intent, initialSnapshotModel: nil)
            store.setLimitPriceText("4")
            XCTAssertEqual(store.payoffSpec != nil, intent == .buyToOpen || intent == .sellToOpen)
        }
    }

    func testExtendedHoursPreserveFractionalDayLimitQuantity() throws {
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit,
                               seed: TradeSeedContext(account: makeAccount(), asset: makeAsset()))
        store.setLimitPriceText("100")
        store.setLimitQuantityText("1.9")
        store.setExtendedHours(true)
        XCTAssertEqual(try store.draft.requestPayload().qty, "1.9")
        store.setLimitQuantityText("0.25")
        XCTAssertEqual(try store.draft.requestPayload().qty, "0.25")
    }

    func testCoherentQuoteAfterOpeningGapSizesMarketBuyAtAsk() throws {
        let seed = TradeSeedContext(account: makeAccount(buyingPower: "1000"), asset: makeAsset(),
                                    latestQuote: makeQuote(bid: 119.99, ask: 120.01), latestTrade: makeTrade(price: 100))
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, seed: seed)
        store.fillQuantity(percent: 1)
        XCTAssertEqual(store.estimatedExecutionPrice, Decimal(string: "120.01"))
        let quantity = try XCTUnwrap(Decimal(string: store.draft.quantityText))
        let collaredCost = quantity * Decimal(string: "120.01")! * TradeStore.marketBuySharesCollar
        XCTAssertGreaterThan(quantity, 8)
        XCTAssertLessThanOrEqual(collaredCost, 1000)
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testExactDecimalConversionAvoidsBinaryDoubleDrift() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "10000.00"),
            asset: makeAsset(),
            latestQuote: makeQuote(bid: 729.73, ask: 729.78),
            latestTrade: makeTrade(price: 729.75)
        )
        let store = TradeStore(symbol: "QQQ", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)

        XCTAssertEqual(store.askPrice, Decimal(string: "729.78"))
        XCTAssertEqual(store.bidPrice, Decimal(string: "729.73"))
        XCTAssertEqual(store.estimatedExecutionPrice, Decimal(string: "729.78"))
        XCTAssertEqual(store.estimatedExecutionPriceSource, .ask)
    }

    func testQuickFillMaxInSharesFloorsDownAndNeverExceedsBuyingPower() {
        // Limit order: exact 100 / 1.50 = 66.6666666... -> .plain would round UP to 66.666667 (100.0000005 > 100!)
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "100.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 1.49, ask: 1.50),
            latestTrade: makeTrade(price: 1.50)
        )
        let limitStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        limitStore.setLimitPriceText("1.50")

        limitStore.fillQuickAmount(percent: Decimal(1))

        XCTAssertEqual(limitStore.draft.quantityText, "66.666666")
        XCTAssertTrue(limitStore.validation.canSubmit, "Limit Max quick-fill must never trigger buyExceedsBuyingPower: \(limitStore.validation.errors)")
        XCTAssertLessThanOrEqual(limitStore.estimatedNotional ?? 0, Decimal(100))

        // Market orders default to regular hours only.
        let regularMarketStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)
        XCTAssertFalse(regularMarketStore.draft.extendedHours)
        XCTAssertNil(regularMarketStore.marketExtendedHoursLimitPrice)

        // Market buy with extended hours turned on routes via exact rounded +3% protective limit:
        // 1.50 * 1.03 = 1.545 -> rounded up to $1.55 -> floor(100 / 1.55) = 64.516129
        let marketStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, extendedHours: true, sizingMode: .shares, seed: seed)
        XCTAssertTrue(marketStore.draft.extendedHours)
        XCTAssertEqual(marketStore.marketExtendedHoursLimitPrice, Decimal(string: "1.55"))
        marketStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(marketStore.draft.quantityText, "64.516129")
        let wirePayload = try? marketStore.resolvedSubmissionDraft(for: marketStore.draft).requestPayload()
        XCTAssertEqual(wirePayload?.type, "limit")
        XCTAssertEqual(wirePayload?.limit_price, "1.55")
        XCTAssertEqual(wirePayload?.extended_hours, true)
        XCTAssertEqual(wirePayload?.time_in_force, "day")
        XCTAssertEqual(wirePayload?.qty, "64.516129")
        XCTAssertNil(wirePayload?.notional)
        XCTAssertLessThanOrEqual((Decimal(string: marketStore.draft.quantityText) ?? 0) * Decimal(string: "1.55")!, Decimal(100))
        XCTAssertTrue(marketStore.validation.canSubmit)
    }

    func testMarketExtendedHoursNotionalAndSellRouteAsMarketableLimitOrders() throws {
        let position = makePosition(
            quantity: "10",
            quantityAvailable: "10",
            marketValue: "1000.00",
            currentPrice: "100.00"
        )
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            position: position,
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )

        // Notional market buy ($500) converts to Alpaca-compliant DAY extended-hours limit qty at +3% ($103.00).
        let buyStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)
        XCTAssertFalse(buyStore.draft.extendedHours)
        buyStore.setExtendedHours(true)
        XCTAssertTrue(buyStore.draft.extendedHours)
        buyStore.setSimpleInputText("500")
        XCTAssertTrue(buyStore.validation.canSubmit)
        let buyWire = try buyStore.resolvedSubmissionDraft(for: buyStore.draft).requestPayload()
        XCTAssertEqual(buyWire.type, "limit")
        XCTAssertEqual(buyWire.limit_price, "103")
        XCTAssertEqual(buyWire.extended_hours, true)
        XCTAssertNil(buyWire.notional)
        XCTAssertEqual(buyWire.qty, "4.854368")

        // Market sell (10 shares) routes as DAY extended-hours limit at -3% ($96.90).
        let sellStore = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, extendedHours: true, sizingMode: .shares, seed: seed)
        XCTAssertTrue(sellStore.draft.extendedHours)
        sellStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertTrue(sellStore.validation.canSubmit)
        let sellWire = try sellStore.resolvedSubmissionDraft(for: sellStore.draft).requestPayload()
        XCTAssertEqual(sellWire.type, "limit")
        XCTAssertEqual(sellWire.limit_price, "96.9")
        XCTAssertEqual(sellWire.extended_hours, true)
        XCTAssertEqual(sellWire.qty, "10")

        // Disabling extended hours reverts cleanly to native regular-hours market order.
        sellStore.setExtendedHours(false)
        let regularWire = try sellStore.resolvedSubmissionDraft(for: sellStore.draft).requestPayload()
        XCTAssertEqual(regularWire.type, "market")
        XCTAssertNil(regularWire.limit_price)
        XCTAssertNil(regularWire.extended_hours)
    }

    func testOrderSessionKindDistinguishesPreMarketAfterHoursAndOvernight() throws {
        // EST (UTC-5) in November 2026:
        // 2026-11-26 is Thursday:
        // 05:30 ET = 10:30 UTC -> Pre-Market
        let preMarketDate = try XCTUnwrap(AlpacaDateParser.date("2026-11-26T10:30:00Z"))
        XCTAssertEqual(OrderSessionKind.resolve(at: preMarketDate, isFilled: true), .preMarket)
        XCTAssertEqual(OrderSessionKind.resolve(at: preMarketDate, isFilled: false), .preMarket)

        // 11:00 ET = 16:00 UTC -> Regular (nil when filled, .extended when still open)
        let regularDate = try XCTUnwrap(AlpacaDateParser.date("2026-11-26T16:00:00Z"))
        XCTAssertNil(OrderSessionKind.resolve(at: regularDate, isFilled: true))
        XCTAssertEqual(OrderSessionKind.resolve(at: regularDate, isFilled: false), .extended)

        // 17:30 ET = 22:30 UTC -> After-Hours
        let afterHoursDate = try XCTUnwrap(AlpacaDateParser.date("2026-11-26T22:30:00Z"))
        XCTAssertEqual(OrderSessionKind.resolve(at: afterHoursDate, isFilled: true), .afterHours)

        // 22:55 ET = 03:55 UTC next day (Beijing 11:55) -> Overnight
        let overnightDate = try XCTUnwrap(AlpacaDateParser.date("2026-11-27T03:55:35Z"))
        XCTAssertEqual(OrderSessionKind.resolve(at: overnightDate, isFilled: true), .overnight)
    }

    func testOrderPerformanceSnapshotCalculatesFilledPLAndOpenPriceGap() {
        func makeOrder(
            side: String,
            status: String,
            qty: String = "10",
            filledQty: String = "0",
            filledAvg: String? = nil,
            limitPrice: String? = nil
        ) -> AlpacaOrder {
            AlpacaOrder(
                id: "ord-1",
                clientOrderID: nil,
                createdAt: nil,
                updatedAt: nil,
                submittedAt: nil,
                filledAt: nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: "QQQ",
                assetClass: "us_equity",
                quantity: qty,
                filledQuantity: filledQty,
                filledAveragePrice: filledAvg,
                notional: nil,
                orderClass: nil,
                orderType: limitPrice == nil ? "market" : "limit",
                side: side,
                type: limitPrice == nil ? "market" : "limit",
                positionIntent: nil,
                timeInForce: "day",
                limitPrice: limitPrice,
                stopPrice: nil,
                status: status,
                extendedHours: true,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        }

        // Filled buy still open: 10 @ $100, live $110 -> Unrealized +$100 (+10%)
        let filledBuy = makeOrder(side: "buy", status: "filled", filledQty: "10", filledAvg: "100")
        if case let .unrealized(metrics) = OrderPerformanceSnapshot.resolve(order: filledBuy, currentPrice: 110) {
            XCTAssertFalse(metrics.isShort)
            XCTAssertEqual(metrics.pnlAmount, Decimal(100))
            XCTAssertEqual(metrics.pnlPercent, 0.10, accuracy: 0.0001)
            XCTAssertEqual(metrics.marketValue, Decimal(1100))
        } else {
            XCTFail("Expected unrealized P&L for open filled buy order")
        }

        // Filled sell with no prior buy in history -> nil (never compare closed sell against live price)
        let filledSell = makeOrder(side: "sell", status: "filled", filledQty: "10", filledAvg: "100")
        XCTAssertNil(OrderPerformanceSnapshot.resolve(order: filledSell, currentPrice: 95))

        // Open limit order: limit $100, live $102 -> +2% price gap
        let openLimit = makeOrder(side: "buy", status: "accepted", limitPrice: "100")
        if case let .openPriceGap(isLimit, target, current, gap) = OrderPerformanceSnapshot.resolve(order: openLimit, currentPrice: 102) {
            XCTAssertTrue(isLimit)
            XCTAssertEqual(target, Decimal(100))
            XCTAssertEqual(current, Decimal(102))
            XCTAssertEqual(gap, 0.02, accuracy: 0.0001)
        } else {
            XCTFail("Expected openPriceGap for open limit order")
        }

        // Canceled order with 0 filled -> nil (no fake P&L)
        let canceled = makeOrder(side: "buy", status: "canceled", limitPrice: "100")
        XCTAssertNil(OrderPerformanceSnapshot.resolve(order: canceled, currentPrice: 102))
    }

    func testNonFractionableAssetQuickFillFloorsToWholeShares() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "100.00"),
            asset: makeAsset(fractionable: false),
            latestQuote: makeQuote(bid: 14.95, ask: 15.00),
            latestTrade: makeTrade(price: 15.00)
        )
        let limitStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        limitStore.setLimitPriceText("15.00")

        limitStore.fillQuickAmount(percent: Decimal(1))

        XCTAssertEqual(limitStore.draft.quantityText, "6")
        XCTAssertEqual(limitStore.estimatedNotional, Decimal(90))
        XCTAssertTrue(limitStore.validation.canSubmit, "Whole-share floor should pass validation: \(limitStore.validation.errors)")
    }

    func testSellUsesAvailableQuantityWhenSharesReservedByOpenOrders() {
        let position = makePosition(
            quantity: "273.721435",
            quantityAvailable: "133.860717",
            marketValue: "200000.00",
            currentPrice: "730.00"
        )
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "50000.00"),
            asset: makeAsset(fractionable: true),
            position: position,
            latestQuote: makeQuote(bid: 730.00, ask: 730.10),
            latestTrade: makeTrade(price: 730.05)
        )
        let store = TradeStore(symbol: "QQQ", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)

        XCTAssertEqual(store.availableSellQuantity, Decimal(string: "133.860717"))

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "133.860717")
        XCTAssertTrue(store.validation.canSubmit, "Max sell of available shares should be valid: \(store.validation.errors)")

        // Attempting to sell more than available (even if <= total position) must fail
        store.setSimpleInputText("200")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertEqual(store.validation.firstIssue?.kind, .sellExceedsPosition)
    }

    // MARK: - Broker order limits and Longbridge-shaped accounts

    func testLongbridgeMarginAccountInDebtBuysOnlyWithMarginAndCanShort() {
        // Longbridge reports cash already borrowed against: no cash buying power, margin buying power left.
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "11361.84", cash: "5058.31", nonMarginableBuyingPower: "0", shortingEnabled: true),
            asset: makeAsset(symbol: "TSLA", fractionable: false, marginable: true, shortable: true),
            latestQuote: makeQuote(bid: 357.20, ask: 357.50),
            latestTrade: makeTrade(price: 357.40)
        )
        let buy = TradeStore(symbol: "TSLA", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)
        XCTAssertEqual(buy.cashBuyingPower, 0)
        XCTAssertTrue(buy.canToggleMarginMode)
        buy.setSimpleInputText("1")
        XCTAssertEqual(buy.validation.firstIssue?.kind, .buyExceedsBuyingPower)
        buy.setMarginEnabled(true)
        XCTAssertTrue(buy.validation.canSubmit, "\(buy.validation.errors)")

        let sell = TradeStore(symbol: "TSLA", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)
        XCTAssertTrue(sell.canToggleMarginMode)
    }

    func testUnreportedShortingHidesTheShortSwitch() {
        // A broker that did not report shorting (decoded as false) must not offer a short sale.
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: false),
            asset: makeAsset(fractionable: false, shortable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)
        XCTAssertFalse(store.canToggleMarginMode)
        XCTAssertNil(store.orderLimitsRequest)
    }

    func testShortSaleUsesBrokerShortLimitWhenGiven() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: true),
            asset: makeAsset(fractionable: false, shortable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)
        store.setMarginEnabled(true)
        let request = store.orderLimitsRequest
        XCTAssertEqual(request?.symbol, "AAPL")
        XCTAssertEqual(request?.side, .sell)
        XCTAssertEqual(request?.price, 103)

        store.setOrderLimits(BrokerOrderLimits(maxShortQuantity: 50), for: request)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "50")
        XCTAssertTrue(store.validation.canSubmit, "\(store.validation.errors)")

        store.setSimpleInputText("60")
        XCTAssertEqual(store.validation.firstIssue?.kind, .shortExceedsBuyingPower)

        // Limits for another symbol are ignored: back to buying power (20000 / 103 = 194).
        store.setOrderLimits(BrokerOrderLimits(maxShortQuantity: 5), for: TradeOrderLimitsRequest(symbol: "MSFT", side: .sell, price: 100))
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "194")
    }

    func testBuyIsCappedByBrokerLimitForTheFundingMode() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        store.draft.limitPriceText = "100"
        let request = store.orderLimitsRequest
        XCTAssertEqual(request?.price, 100)
        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 40, maxMarginBuyQuantity: 150), for: request)

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "40")
        store.setSimpleInputText("41")
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)

        store.setMarginEnabled(true)
        store.setSimpleInputText("150")
        XCTAssertTrue(store.validation.canSubmit, "\(store.validation.errors)")
        store.setSimpleInputText("151")
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)
    }

    func testOrderLimitPricesAreRoundedToThreeSignificantDigits() {
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "357.46")!, 3), 358)
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "25.137")!, 3), Decimal(string: "25.2"))
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "1234.5")!, 3), 1240)
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "0.04567")!, 3), Decimal(string: "0.0457"))
        XCTAssertEqual(TradeStore.significantDigits(Decimal(100), 3), 100)
        XCTAssertEqual(TradeStore.significantDigits(Decimal(string: "25.1")!, 3), Decimal(string: "25.1"))
    }

    func testRaisingLimitPriceInvalidatesStaleOrderLimitsAndKeepsBuyingPowerCheck() {
        // Sell short: raising price from $100 to $500 must invalidate $100 limits and enforce buying power.
        let sellSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: true),
            asset: makeAsset(fractionable: false, shortable: true),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let sellStore = TradeStore(symbol: "AAPL", side: .sell, orderType: .limit, sizingMode: .shares, seed: sellSeed)
        sellStore.draft.limitPriceText = "100"
        sellStore.setMarginEnabled(true)
        sellStore.setOrderLimits(BrokerOrderLimits(maxShortQuantity: 200), for: sellStore.orderLimitsRequest)
        XCTAssertNotNil(sellStore.activeOrderLimits)

        sellStore.draft.limitPriceText = "500"
        XCTAssertNil(sellStore.activeOrderLimits)
        sellStore.setSimpleInputText("200")
        XCTAssertEqual(sellStore.validation.firstIssue?.kind, .shortExceedsBuyingPower)
        sellStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(sellStore.draft.quantityText, "40")

        // Even if stale limits were somehow present, buying power validation still blocks oversized shorts.
        sellStore.setOrderLimits(BrokerOrderLimits(maxShortQuantity: 200), for: sellStore.orderLimitsRequest)
        sellStore.setSimpleInputText("50")
        XCTAssertEqual(sellStore.validation.firstIssue?.kind, .shortExceedsBuyingPower)

        // Buy: raising limit price invalidates earlier limits.
        let buySeed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let buyStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: buySeed)
        buyStore.draft.limitPriceText = "100"
        buyStore.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 80, maxMarginBuyQuantity: 150), for: buyStore.orderLimitsRequest)
        XCTAssertNotNil(buyStore.activeOrderLimits)

        buyStore.draft.limitPriceText = "200"
        XCTAssertNil(buyStore.activeOrderLimits)
        buyStore.setSimpleInputText("60")
        XCTAssertEqual(buyStore.validation.firstIssue?.kind, .buyExceedsBuyingPower)
    }

    func testBuyQuickFillPercentagesScaleWithBrokerLimitAndZeroDisablesQuickFill() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        store.draft.limitPriceText = "100"
        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 40, maxMarginBuyQuantity: 150), for: store.orderLimitsRequest)

        store.fillQuickAmount(percent: Decimal(string: "0.25")!)
        XCTAssertEqual(store.draft.quantityText, "10")
        store.fillQuickAmount(percent: Decimal(string: "0.5")!)
        XCTAssertEqual(store.draft.quantityText, "20")
        store.fillQuickAmount(percent: Decimal(string: "0.75")!)
        XCTAssertEqual(store.draft.quantityText, "30")
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "40")

        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 0, maxMarginBuyQuantity: 150), for: store.orderLimitsRequest)
        XCTAssertFalse(store.quickFillAvailable)
    }

    func testNotionalBuyRespectsBrokerOrderLimits() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)
        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 40, maxMarginBuyQuantity: 150), for: store.orderLimitsRequest)

        XCTAssertTrue(store.quickFillAvailable)
        store.fillQuickAmount(percent: Decimal(1))
        // Effective price for buy orderLimitsRequest is 100 * 1.03 = 103, so 40 * 103 = 4120.
        XCTAssertEqual(store.draft.notionalText, "4120")

        store.setSimpleInputText("5000")
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)
        store.setSimpleInputText("3500")
        XCTAssertTrue(store.validation.canSubmit, "\(store.validation.errors)")

        store.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 0, maxMarginBuyQuantity: 150), for: store.orderLimitsRequest)
        XCTAssertFalse(store.quickFillAvailable)
        store.setSimpleInputText("100")
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)
    }

    func testShortCoverBuyAndLockedLongPositionBehavior() {
        // Short-cover buy: holding -10 shares allows partial/full cover even when maxCashBuyQuantity is smaller.
        let shortCoverSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "5000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            position: makePosition(quantity: "-10", quantityAvailable: "-10"),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let coverStore = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: shortCoverSeed)
        coverStore.draft.limitPriceText = "100"
        coverStore.setOrderLimits(BrokerOrderLimits(maxCashBuyQuantity: 2, maxMarginBuyQuantity: 5), for: coverStore.orderLimitsRequest)

        coverStore.setSimpleInputText("5")
        XCTAssertTrue(coverStore.isClosingShortPosition)
        XCTAssertTrue(coverStore.validation.canSubmit, "\(coverStore.validation.errors)")

        coverStore.setSimpleInputText("10")
        XCTAssertTrue(coverStore.isClosingShortPosition)
        XCTAssertTrue(coverStore.validation.canSubmit, "\(coverStore.validation.errors)")

        // Over-covering flips into a new long and must respect broker buy limit (2).
        coverStore.setSimpleInputText("12")
        XCTAssertFalse(coverStore.isClosingShortPosition)
        XCTAssertEqual(coverStore.validation.firstIssue?.kind, .buyExceedsBuyingPower)

        // Quick-fill 100% covers up to 10 shares even if old input had triggered isClosingShortPosition.
        coverStore.setSimpleInputText("5")
        coverStore.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(coverStore.draft.quantityText, "10")

        // Locked long position (held=10, available=0) must not request short-sale limits.
        let lockedLongSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: true),
            asset: makeAsset(fractionable: false, shortable: true),
            position: makePosition(quantity: "10", quantityAvailable: "0"),
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let lockedStore = TradeStore(symbol: "AAPL", side: .sell, orderType: .limit, sizingMode: .shares, seed: lockedLongSeed)
        lockedStore.draft.limitPriceText = "100"
        XCTAssertNil(lockedStore.orderLimitsRequest)
    }

    func testLoadOrderLimitsHandlesCancellationOutOfOrderAccountSwitchAndErrors() async throws {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: false, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        store.draft.limitPriceText = "100"
        let req100 = try XCTUnwrap(store.orderLimitsRequest)

        let session = ScriptedOrderLimitsSession()
        var currentAccount = "acct-lb-1"

        // 1. Out-of-order / superseded request: first call pauses; second request finishes first, first must not overwrite.
        session.setResponse(BrokerOrderLimits(maxCashBuyQuantity: 11, maxMarginBuyQuantity: 22), forPrice: 100, gated: true)

        let firstTask = Task {
            await store.loadOrderLimits(
                for: req100,
                accountID: currentAccount,
                isEnabled: true,
                session: session,
                debounce: .zero,
                currentAccountID: { currentAccount }
            )
        }
        try await Task.sleep(for: .milliseconds(20))
        // Start a second load while the first is in flight.
        session.setResponse(BrokerOrderLimits(maxCashBuyQuantity: 33, maxMarginBuyQuantity: 44), forPrice: 100, gated: false)
        await store.loadOrderLimits(
            for: req100,
            accountID: currentAccount,
            isEnabled: true,
            session: session,
            debounce: .zero,
            currentAccountID: { currentAccount }
        )
        XCTAssertEqual(store.activeOrderLimits?.maxCashBuyQuantity, 33)

        session.releaseGate()
        await firstTask.value
        XCTAssertEqual(store.activeOrderLimits?.maxCashBuyQuantity, 33)

        // 2. Switching accounts clears limits immediately.
        store.setActiveAccountID("acct-lb-2")
        currentAccount = "acct-lb-2"
        XCTAssertNil(store.activeOrderLimits)

        // 3. Error clears limits.
        await store.loadOrderLimits(
            for: req100,
            accountID: currentAccount,
            isEnabled: true,
            session: session,
            debounce: .zero,
            currentAccountID: { currentAccount }
        )
        XCTAssertNotNil(store.activeOrderLimits)
        session.setFailure(APIClientError.emptyResponse)
        await store.loadOrderLimits(
            for: req100,
            accountID: currentAccount,
            isEnabled: true,
            session: session,
            debounce: .zero,
            currentAccountID: { currentAccount }
        )
        XCTAssertNil(store.activeOrderLimits)

        // 4. Debounce cancellation before session call.
        session.setFailure(nil)
        let callsBefore = session.callCount
        let cancelledTask = Task {
            await store.loadOrderLimits(
                for: req100,
                accountID: currentAccount,
                isEnabled: true,
                session: session,
                debounce: .milliseconds(300),
                currentAccountID: { currentAccount }
            )
        }
        try await Task.sleep(for: .milliseconds(20))
        cancelledTask.cancel()
        await cancelledTask.value
        XCTAssertEqual(session.callCount, callsBefore)
    }

    func testLongbridgeOrderLimitsWireFormat() throws {
        let request = EstimateLongbridgeOrderLimitsRequestDTO(identityID: "id-1", symbol: "TSLA", side: .sell, price: Decimal(string: "357.5")!)
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: String]
        XCTAssertEqual(body, ["identityId": "id-1", "symbol": "TSLA", "side": "ORDER_SIDE_SELL", "price": "357.5"])

        let json = #"{"limits":{"maxCashBuyQty":"0","maxMarginBuyQty":"105"}}"#
        let response = try JSONDecoder().decode(EstimateLongbridgeOrderLimitsResponseDTO.self, from: Data(json.utf8))
        XCTAssertEqual(response.toModel(), BrokerOrderLimits(maxCashBuyQuantity: 0, maxMarginBuyQuantity: 105, maxShortQuantity: nil))
    }

    func testSpotSellQuickFillDoesNotOpenShortPositionWhenHoldingZeroShares() {
        // By default (isMarginEnabled == false), spot sell must block both quick-fill and manual short entry.
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00", shortingEnabled: true),
            asset: makeAsset(fractionable: true, shortable: true),
            position: nil,
            latestQuote: makeQuote(bid: 99.90, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .shares, seed: seed)

        XCTAssertFalse(store.isMarginEnabled)
        XCTAssertTrue(store.canToggleMarginMode)
        XCTAssertFalse(store.quickFillAvailable)
        XCTAssertNil(store.sellQuickFillQuantityBase)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "")
        XCTAssertNil(store.activeQuickFillPercent)

        // Manual short entry is hard-blocked while margin mode is OFF.
        store.setSimpleInputText("5")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertEqual(store.validation.firstIssue?.kind, .sellExceedsPosition)

        // Opting into margin/short mode unlocks buffered whole-share shorting.
        store.setMarginEnabled(true)
        XCTAssertTrue(store.isShortSellModeActive)
        XCTAssertTrue(store.quickFillAvailable)
        store.fillQuickAmount(percent: Decimal(1))
        // 20000 / (100 * 1.03) = 194.17 -> 194 whole shares
        XCTAssertEqual(store.draft.quantityText, "194")
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testBuyQuickFillUsesCashBuyingPowerWithoutMarginAndToggleUnlocksMargin() {
        // Margin account: $20,000 total buying power (2x), $10,000 cash, $8,000 non-marginable (after $2,000 open hold).
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "8000.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        XCTAssertFalse(store.isMarginEnabled)
        XCTAssertTrue(store.canToggleMarginMode)
        XCTAssertEqual(store.cashBuyingPower, Decimal(8000))
        XCTAssertEqual(store.buyingPower, Decimal(8000))
        XCTAssertEqual(store.accountBuyingPower, Decimal(20000))

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "8000")
        XCTAssertTrue(store.validation.canSubmit)

        // Manual input exceeding cash ($12,000) is hard-blocked when margin mode is OFF.
        store.setSimpleInputText("12000")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertEqual(store.validation.firstIssue?.kind, .buyExceedsBuyingPower)

        // Opting into margin mode unlocks buying up to $20,000 and still flags margin warning on confirmation snapshot.
        store.setMarginEnabled(true)
        XCTAssertEqual(store.buyingPower, Decimal(20000))
        XCTAssertTrue(store.validation.canSubmit)
        let snapshot = TradeOrderConfirmationSnapshot(store: store, environment: .paper)
        XCTAssertTrue(snapshot.usesMarginBuyingPower)

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "20000")
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testShortCoverBuyIsAllowedEvenWhenCashBuyingPowerIsInsufficient() {
        let shortPosition = makePosition(
            quantity: "-10",
            quantityAvailable: "-10",
            marketValue: "-1000.00",
            currentPrice: "100.00"
        )
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "5000.00", cash: "200.00", nonMarginableBuyingPower: "200.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            position: shortPosition,
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .shares, seed: seed)

        store.setSimpleInputText("10")
        XCTAssertFalse(store.isMarginEnabled)
        XCTAssertTrue(store.validation.canSubmit, "Covering an existing short position must never be blocked by cash-only guard")
    }

    func testNotionalBelowOneDollarIsRejectedAndZeroQuickFillDoesNotHighlightPercent() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "2.00", cash: "2.00", nonMarginableBuyingPower: "2.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        // Manual $0.50 notional is rejected by Alpaca's $1 minimum rule.
        store.setSimpleInputText("0.50")
        XCTAssertFalse(store.validation.canSubmit)
        XCTAssertEqual(store.validation.firstIssue?.kind, .notionalBelowMinimum)

        // Tapping 25% of $2.00 = $0.50 (< $1.00) must not fill invalid amount or highlight 25%.
        store.setSimpleInputText("1.50")
        store.fillQuickAmount(percent: Decimal(string: "0.25")!)
        XCTAssertNil(store.activeQuickFillPercent)
        XCTAssertEqual(store.draft.notionalText, "1.50")
    }

    func testSwitchingMarketMaxNotionalToLimitClampsAgainstResolvedLimitPrice() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00", cash: "1000.00", nonMarginableBuyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 100.00, ask: 102.00),
            latestTrade: makeTrade(price: 101.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "1000")

        store.prepareLimitOrder()
        XCTAssertEqual(store.draft.orderType, .limit)
        XCTAssertEqual(store.sizingMode, .shares)
        XCTAssertLessThanOrEqual(store.estimatedNotional ?? 0, Decimal(1000))
        XCTAssertTrue(store.validation.canSubmit)

        // Clearing limit price disables buy quick-fill instead of falling back to market ask.
        store.setLimitPriceText("")
        XCTAssertFalse(store.quickFillAvailable)
    }

    func testOptionBuyToCloseUsesClosingBuyingPowerWhenStockMarginCashIsNegative() {
        let store = OptionTradeStore(
            contractSymbol: "NVDA261218C00140000",
            initialIntent: .buyToClose,
            initialSnapshotModel: nil
        )
        let account = AlpacaAccount(
            id: "acct-opt",
            accountNumber: "123456",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: "15000.00",
            regtBuyingPower: nil,
            daytradingBuyingPower: nil,
            effectiveBuyingPower: nil,
            nonMarginableBuyingPower: "0.00",
            optionsBuyingPower: "2000.00",
            bodDtbp: nil,
            cash: "-500.00",
            accruedFees: nil,
            portfolioValue: "10000.00",
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "2",
            shortingEnabled: true,
            equity: "10000.00",
            lastEquity: "10000.00",
            longMarketValue: nil,
            shortMarketValue: nil,
            positionMarketValue: nil,
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: 2,
            optionsTradingLevel: 2,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
        let shortOpt = Holding(
            assetID: "opt-1",
            symbol: "NVDA261218C00140000",
            exchange: "OPRA",
            assetClass: "us_option",
            assetMarginable: false,
            quantity: "-2",
            quantityAvailable: "-2",
            averageEntryPrice: "4.00",
            side: "short",
            marketValue: "-800.00",
            costBasis: "-800.00",
            unrealizedPL: "0.00",
            unrealizedPLPC: "0.00",
            unrealizedIntradayPL: "0.00",
            unrealizedIntradayPLPC: "0.00",
            currentPrice: "4.00",
            lastDayPrice: "4.00",
            changeToday: "0.00"
        )

        store.configureForTesting(account: account, position: shortOpt)
        store.setLimitPriceText("4.00")
        XCTAssertEqual(store.optionsBuyingPower, Decimal(2000))
        XCTAssertEqual(store.maxContractsAvailable, 2)

        store.fillContracts(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "2")
        XCTAssertTrue(store.validation.canSubmit)

        // Switching to buyToOpen strictly enforces cash-only ($0 because cash is negative).
        store.intent = .buyToOpen
        XCTAssertEqual(store.optionsBuyingPower, Decimal(0))
        XCTAssertEqual(store.maxContractsAvailable, 0)
    }

    func testNegativeCashAccountDisablesBuyQuickFillInsteadOfBorrowingMargin() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "45000.00", cash: "-2500.00", nonMarginableBuyingPower: "0.00"),
            asset: makeAsset(fractionable: true, marginable: true),
            latestQuote: makeQuote(bid: 99.95, ask: 100.00),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        XCTAssertEqual(store.cashBuyingPower, Decimal(0))
        XCTAssertFalse(store.quickFillAvailable)
        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.draft.notionalText, "")
    }

    func testSellMaxInNotionalModeLiquidatesExactAvailableShares() {
        let position = makePosition(
            quantity: "64.5",
            quantityAvailable: "64.5",
            marketValue: "6450.00",
            currentPrice: "100.00"
        )
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "20000.00", cash: "10000.00", nonMarginableBuyingPower: "10000.00"),
            asset: makeAsset(fractionable: true),
            position: position,
            latestQuote: makeQuote(bid: 100.00, ask: 100.05),
            latestTrade: makeTrade(price: 100.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .sell, orderType: .market, sizingMode: .notional, seed: seed)

        store.fillQuickAmount(percent: Decimal(1))
        XCTAssertEqual(store.sizingMode, .shares)
        XCTAssertEqual(store.draft.quantityText, "64.5")
        XCTAssertEqual(store.draft.notionalText, "")
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testBidirectionalNotionalAndSharesEstimationAndToggle() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "5000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.90, ask: 200.00),
            latestTrade: makeTrade(price: 199.95)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        store.setSimpleInputText("500")
        XCTAssertEqual(store.estimatedNotional, Decimal(500))
        XCTAssertEqual(store.estimatedQuantity, Decimal(string: "2.5"))

        store.toggleSizingMode()
        XCTAssertEqual(store.sizingMode, .shares)
        XCTAssertEqual(store.draft.quantityText, "2.5")
        XCTAssertEqual(store.draft.notionalText, "")
        XCTAssertEqual(store.estimatedNotional, Decimal(500))

        store.toggleSizingMode()
        XCTAssertEqual(store.sizingMode, .notional)
        XCTAssertEqual(store.draft.notionalText, "500")
        XCTAssertEqual(store.draft.quantityText, "")
    }

    func testTradeInputFormatSanitizeDropsFractionForWholeNumberFields() {
        XCTAssertEqual(TradeInputFormat.sanitize("10.5", maxFractionDigits: 0), "10")
        XCTAssertEqual(TradeInputFormat.sanitize("1,5", maxFractionDigits: 0), "1")
        XCTAssertEqual(TradeInputFormat.sanitize("12.", maxFractionDigits: 0), "12")
        XCTAssertEqual(TradeInputFormat.sanitize("10.5", maxFractionDigits: 6), "10.5")
        XCTAssertEqual(TradeInputFormat.sanitizePrice("12.345"), "12.34")
        XCTAssertEqual(TradeInputFormat.sanitizePrice("0,12345"), "0.1234")
    }

    func testTradeInputFormatKeyApplicationAndDisplayGrouping() {
        var text = ""
        text = TradeInputFormat.applyKey(.digit("1"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("2"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("3"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("4"), to: text, maxFractionDigits: 2)
        XCTAssertEqual(text, "1234")
        XCTAssertEqual(TradeInputFormat.formattedDisplay(text), "1,234")

        text = TradeInputFormat.applyKey(.decimal, to: text, maxFractionDigits: 2)
        XCTAssertEqual(text, "1234.")
        XCTAssertEqual(TradeInputFormat.formattedDisplay(text), "1,234.")

        // Second decimal is ignored
        XCTAssertEqual(TradeInputFormat.applyKey(.decimal, to: text, maxFractionDigits: 2), "1234.")

        text = TradeInputFormat.applyKey(.digit("5"), to: text, maxFractionDigits: 2)
        text = TradeInputFormat.applyKey(.digit("6"), to: text, maxFractionDigits: 2)
        // Third decimal digit is ignored when maxFractionDigits == 2
        text = TradeInputFormat.applyKey(.digit("7"), to: text, maxFractionDigits: 2)
        XCTAssertEqual(text, "1234.56")
        XCTAssertEqual(TradeInputFormat.formattedDisplay(text), "1,234.56")

        // Decimal blocked when maxFractionDigits == 0 (non-fractionable shares)
        XCTAssertEqual(TradeInputFormat.applyKey(.decimal, to: "5", maxFractionDigits: 0), "5")

        // Leading decimal becomes "0."
        XCTAssertEqual(TradeInputFormat.applyKey(.decimal, to: "", maxFractionDigits: 2), "0.")

        // Clear resets to empty
        XCTAssertEqual(TradeInputFormat.applyKey(.clear, to: text, maxFractionDigits: 2), "")
        XCTAssertEqual(TradeInputFormat.formattedDisplay(""), "0")

        // Enforces realistic max integer & total digit limits to prevent layout overflow
        let maxedNotional = TradeInputFormat.applyKey(
            .digit("9"),
            to: "99999999",
            maxIntegerDigits: TradeInputLimit.notionalMaxIntegerDigits,
            maxFractionDigits: 2,
            maxTotalDigits: TradeInputLimit.notionalMaxTotalDigits
        )
        XCTAssertEqual(maxedNotional, "99999999")

        let maxedPrice = TradeInputFormat.applyKey(
            .digit("5"),
            to: "999999",
            maxIntegerDigits: TradeInputLimit.priceMaxIntegerDigits,
            maxFractionDigits: 2,
            maxTotalDigits: TradeInputLimit.priceMaxTotalDigits
        )
        XCTAssertEqual(maxedPrice, "999999")

        let maxedShares = TradeInputFormat.applyKey(
            .digit("9"),
            to: "1234.567891",
            maxIntegerDigits: TradeInputLimit.sharesMaxIntegerDigits,
            maxFractionDigits: 6,
            maxTotalDigits: TradeInputLimit.sharesMaxTotalDigits
        )
        XCTAssertEqual(maxedShares, "1234.567891")
    }

    func testAssetDetailTradeBarScrollVisibilityBehavior() {
        let tracker = AssetDetailTradeBarScrollTracker()
        XCTAssertTrue(tracker.isVisible)

        // Establish initial offset at top
        XCTAssertNil(tracker.update(offsetY: 0, maxOffsetY: 600, isUserDriven: true))
        XCTAssertTrue(tracker.isVisible)

        // Small downward jitter below threshold stays visible
        XCTAssertNil(tracker.update(offsetY: 18, maxOffsetY: 600, isUserDriven: true))
        XCTAssertTrue(tracker.isVisible)

        // Scrolling down past threshold hides the trade bar
        XCTAssertEqual(tracker.update(offsetY: 50, maxOffsetY: 600, isUserDriven: true), false)
        XCTAssertFalse(tracker.isVisible)

        // Bottom overscroll bounce must NOT falsely reveal the bar
        XCTAssertNil(tracker.update(offsetY: 600, maxOffsetY: 600, isUserDriven: true))
        XCTAssertNil(tracker.update(offsetY: 640, maxOffsetY: 600, isUserDriven: true))
        XCTAssertNil(tracker.update(offsetY: 605, maxOffsetY: 600, isUserDriven: true))
        XCTAssertFalse(tracker.isVisible)

        // Deliberate upward scroll reveals the bar
        XCTAssertEqual(tracker.update(offsetY: 580, maxOffsetY: 600, isUserDriven: true), true)
        XCTAssertTrue(tracker.isVisible)

        // Pull-to-refresh negative offset keeps the bar visible
        XCTAssertNil(tracker.update(offsetY: -45, maxOffsetY: 600, isUserDriven: true))
        XCTAssertTrue(tracker.isVisible)

        // Hide again then return to top reveals even if not user-driven (e.g. status-bar tap to top)
        XCTAssertNil(tracker.update(offsetY: 20, maxOffsetY: 600, isUserDriven: true))
        XCTAssertEqual(tracker.update(offsetY: 80, maxOffsetY: 600, isUserDriven: true), false)
        XCTAssertEqual(tracker.update(offsetY: 0, maxOffsetY: 600, isUserDriven: false), true)
        XCTAssertTrue(tracker.isVisible)
    }

    func testLimitOrderPriceSteppingAndTimeInForceRules() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.98, ask: 200.02),
            latestTrade: makeTrade(price: 200.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .market, sizingMode: .notional, seed: seed)

        // Switching to limit pre-fills midpoint ($200) and moves to shares mode
        store.prepareLimitOrder()
        XCTAssertEqual(store.draft.orderType, .limit)
        XCTAssertEqual(store.sizingMode, .shares)
        XCTAssertEqual(store.draft.limitPriceText, "200")
        XCTAssertEqual(store.limitPriceDeltaFraction ?? 1, 0, accuracy: 0.0001)

        // Stepping limit price by +1 / -1 uses $0.01 ticks above $1
        store.stepLimitPrice(steps: 1)
        XCTAssertEqual(store.draft.limitPriceText, "200.01")
        store.stepLimitPrice(steps: -2)
        XCTAssertEqual(store.draft.limitPriceText, "199.99")

        // Sub-dollar stepping uses $0.0001 ticks
        store.setLimitPriceText("0.50")
        store.stepLimitPrice(steps: 1)
        XCTAssertEqual(store.draft.limitPriceText, "0.5001")

        // Switching to GTC floors fractional quantity to whole shares and keeps order valid
        store.setLimitPriceText("200")
        store.setLimitQuantityText("2.75")
        store.setTimeInForce(.gtc)
        XCTAssertEqual(store.draft.timeInForce, .gtc)
        XCTAssertEqual(store.draft.quantityText, "2")
        XCTAssertEqual(store.maxShareInputScale, 0)
        XCTAssertTrue(store.validation.canSubmit, "GTC whole-share limit order must be valid: \(store.validation.errors)")

        // Extended hours enabled on limit order stays valid
        store.setExtendedHours(true)
        XCTAssertTrue(store.draft.extendedHours)
        XCTAssertTrue(store.validation.canSubmit, "Extended hours limit order must be valid: \(store.validation.errors)")

        // Switching back to market keeps the user's extended-hours choice and clears explicit limit price
        store.prepareMarketOrder()
        XCTAssertEqual(store.draft.orderType, .market)
        XCTAssertTrue(store.draft.extendedHours)
        XCTAssertEqual(store.draft.limitPriceText, "")
        XCTAssertTrue(store.validation.canSubmit)
    }

    func testLimitOrderTakeProfitStopLossStoreWorkflow() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "5000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.98, ask: 200.02),
            latestTrade: makeTrade(price: 200.00)
        )
        let store = TradeStore(symbol: "AAPL", side: .buy, orderType: .limit, sizingMode: .shares, seed: seed)
        store.setLimitPriceText("200")
        store.setLimitQuantityText("3.5")
        store.setExtendedHours(true)

        XCTAssertTrue(store.canUseTakeProfitStopLoss)

        // Enabling TP/SL disables extended hours, floors fractional qty to whole shares, and locks input scale to 0
        store.setTakeProfitStopLossEnabled(true)
        XCTAssertTrue(store.draft.takeProfitStopLossEnabled)
        XCTAssertFalse(store.draft.extendedHours)
        XCTAssertEqual(store.draft.quantityText, "3")
        XCTAssertEqual(store.maxShareInputScale, 0)
        XCTAssertEqual(store.validation.firstIssue?.kind, .missingTakeProfitOrStopLoss)

        // Extended hours cannot be re-enabled while TP/SL is active
        store.setExtendedHours(true)
        XCTAssertFalse(store.draft.extendedHours)

        // Applying TP (+10%) and SL (-5%) presets computes exact prices, P&L, and 2:1 R/R
        store.applyTakeProfitPreset(percent: Decimal(string: "0.10")!)
        store.applyStopLossPreset(percent: Decimal(string: "0.05")!)
        XCTAssertEqual(store.draft.takeProfitPriceText, "220")
        XCTAssertEqual(store.draft.stopLossPriceText, "190")
        XCTAssertTrue(store.isTakeProfitPresetSelected(Decimal(string: "0.10")!))
        XCTAssertTrue(store.isStopLossPresetSelected(Decimal(string: "0.05")!))
        XCTAssertEqual(store.estimatedTakeProfitPnL, Decimal(60))
        XCTAssertEqual(store.estimatedStopLossPnL, Decimal(-30))
        XCTAssertEqual(store.takeProfitStopLossRiskRewardRatio, Decimal(2))
        XCTAssertTrue(store.validation.canSubmit, "Bracket limit order should be valid: \(store.validation.errors)")

        // Stepping TP and SL uses $0.01 ticks above $1
        store.stepTakeProfitPrice(steps: 1)
        XCTAssertEqual(store.draft.takeProfitPriceText, "220.01")
        store.stepStopLossPrice(steps: -1)
        XCTAssertEqual(store.draft.stopLossPriceText, "189.99")

        // Switching to market clears TP/SL state
        store.prepareMarketOrder()
        XCTAssertFalse(store.draft.takeProfitStopLossEnabled)
    }

    func testWholeSharePreferenceFloorsQuickFillAndAllowsSellMaxDustLiquidation() {
        let buySeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.98, ask: 200.00),
            latestTrade: makeTrade(price: 200.00)
        )
        let buyStore = TradeStore(
            symbol: "AAPL",
            side: .buy,
            orderType: .limit,
            sizingMode: .shares,
            allowsFractionalShares: false,
            seed: buySeed
        )
        buyStore.setLimitPriceText("200")
        XCTAssertEqual(buyStore.maxShareInputScale, 0)
        XCTAssertFalse(buyStore.canUseNotionalSizing)

        // 50% of $1000 at $200 = 2.5 shares -> floors to whole 2 shares
        buyStore.fillQuickAmount(percent: Decimal(string: "0.50")!)
        XCTAssertEqual(buyStore.draft.quantityText, "2")
        XCTAssertTrue(buyStore.validation.canSubmit)

        // Market order keeps shares <-> amount (notional) toggle available while flooring both shares and USD amount to whole shares
        buyStore.prepareMarketOrder()
        XCTAssertTrue(buyStore.canUseNotionalSizing)
        XCTAssertEqual(buyStore.maxShareInputScale, 0)
        buyStore.fillQuickAmount(percent: Decimal(string: "0.50")!)
        XCTAssertEqual(buyStore.draft.quantityText, "2")
        buyStore.toggleSizingMode()
        XCTAssertEqual(buyStore.sizingMode, .notional)

        // Entering $550 at $200 estimates 2 whole shares and submits qty = "2" (not notional)
        buyStore.setSimpleInputText("550")
        XCTAssertEqual(buyStore.estimatedQuantity, Decimal(2))
        let wireWhole = buyStore.resolvedSubmissionDraft(for: buyStore.draft)
        XCTAssertEqual(wireWhole.quantityText, "2")
        XCTAssertEqual(wireWhole.notionalText, "")
        XCTAssertTrue(buyStore.validation.canSubmit)

        // Entering the full $1000 at $200 sizes against the +3% protective price ($206): 4 shares, not 5,
        // so a market fill that ticks up cannot exceed the entered amount or cash buying power.
        buyStore.setSimpleInputText("1000")
        XCTAssertEqual(buyStore.estimatedQuantity, Decimal(4))
        XCTAssertEqual(buyStore.resolvedSubmissionDraft(for: buyStore.draft).quantityText, "4")

        // Entering $100 at $200 estimates 0 whole shares and blocks submission with notionalBelowOneShare
        buyStore.setSimpleInputText("100")
        XCTAssertEqual(buyStore.estimatedQuantity, Decimal(0))
        XCTAssertEqual(buyStore.validation.firstIssue?.kind, .notionalBelowOneShare)
        XCTAssertFalse(buyStore.validation.canSubmit)

        // Selling an existing fractional position (10.3542 shares) with fractional disabled:
        // 50% floors to whole 5 shares, while Max (100%) still liquidates full 10.3542 shares.
        let sellSeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            position: makePosition(quantity: "10.3542", quantityAvailable: "10.3542", currentPrice: "200.00"),
            latestQuote: makeQuote(bid: 200.00, ask: 200.02),
            latestTrade: makeTrade(price: 200.00)
        )
        let sellStore = TradeStore(
            symbol: "AAPL",
            side: .sell,
            orderType: .market,
            sizingMode: .shares,
            allowsFractionalShares: false,
            seed: sellSeed
        )
        XCTAssertTrue(sellStore.canLiquidateFractionalPositionOnSellMax)

        sellStore.fillQuickAmount(percent: Decimal(string: "0.50")!)
        XCTAssertEqual(sellStore.draft.quantityText, "5")

        sellStore.fillQuickAmount(percent: Decimal(string: "1.0")!)
        XCTAssertEqual(sellStore.draft.quantityText, "10.3542")
        XCTAssertTrue(sellStore.validation.canSubmit)
    }

    func testTypedDecimalCanOptIntoFractionalShares() {
        let seed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: true),
            latestQuote: makeQuote(bid: 199.98, ask: 200.00),
            latestTrade: makeTrade(price: 200.00)
        )
        let store = TradeStore(symbol: "AAPL", sizingMode: .shares, allowsFractionalShares: false, seed: seed)
        XCTAssertEqual(store.maxShareInputScale, 0)
        XCTAssertEqual(store.manualShareInputScale, 6)
        XCTAssertTrue(store.canEnableFractionalSharesByInput)

        store.setAllowsFractionalShares(true)
        store.setSimpleInputText("1.5")
        XCTAssertEqual(store.maxShareInputScale, 6)
        XCTAssertFalse(store.canEnableFractionalSharesByInput)
        XCTAssertTrue(store.validation.canSubmit)

        // Orders or assets that cannot take fractions never flip the preference.
        let wholeOnlySeed = TradeSeedContext(
            account: makeAccount(buyingPower: "1000.00"),
            asset: makeAsset(fractionable: false)
        )
        let wholeOnly = TradeStore(symbol: "AAPL", allowsFractionalShares: false, seed: wholeOnlySeed)
        XCTAssertEqual(wholeOnly.manualShareInputScale, 0)
        XCTAssertFalse(wholeOnly.canEnableFractionalSharesByInput)

        let gtc = TradeStore(symbol: "AAPL", orderType: .limit, allowsFractionalShares: false, seed: seed)
        gtc.draft.timeInForce = .gtc
        XCTAssertFalse(gtc.canEnableFractionalSharesByInput)
    }

    func testOptionTradeStorePrecisionSteppingAndContractQuickFill() throws {
        let descriptor = OptionContractDescriptor(symbol: "NVDA261218C00140000")
        let payloadData = Data(#"{"latestQuote":{"bp":4.20,"ap":4.30,"bs":15,"as":20}}"#.utf8)
        let payload = try JSONDecoder().decode(AlpacaOptionSnapshotPayload.self, from: payloadData)
        let snapshot = AlpacaOptionSnapshot(contractSymbol: descriptor.symbol, payload: payload)
        let snapshotModel = OptionDetailSnapshotModel(descriptor: descriptor, snapshot: snapshot)
        let store = OptionTradeStore(
            contractSymbol: "NVDA261218C00140000",
            initialIntent: .buyToOpen,
            initialSnapshotModel: snapshotModel
        )

        let account = AlpacaAccount(
            id: "acct-opt",
            accountNumber: "123456",
            createdAt: nil,
            status: "ACTIVE",
            currency: "USD",
            buyingPower: "1500.00",
            regtBuyingPower: nil,
            daytradingBuyingPower: nil,
            effectiveBuyingPower: nil,
            nonMarginableBuyingPower: nil,
            optionsBuyingPower: "1500.00",
            bodDtbp: nil,
            cash: "1500.00",
            accruedFees: nil,
            portfolioValue: "1500.00",
            patternDayTrader: false,
            tradingBlocked: false,
            transfersBlocked: false,
            accountBlocked: false,
            tradeSuspendedByUser: false,
            multiplier: "2",
            shortingEnabled: true,
            equity: "1500.00",
            lastEquity: "1500.00",
            longMarketValue: nil,
            shortMarketValue: nil,
            positionMarketValue: nil,
            initialMargin: nil,
            maintenanceMargin: nil,
            lastMaintenanceMargin: nil,
            sma: nil,
            daytradeCount: 0,
            balanceAsOf: nil,
            cryptoStatus: nil,
            optionsApprovedLevel: 2,
            optionsTradingLevel: 2,
            cryptoTier: nil,
            intradayAdjustments: nil,
            pendingRegTAFFees: nil
        )
        store.configureForTesting(
            account: account,
            position: makePosition(symbol: "NVDA261218C00140000", quantity: "5", quantityAvailable: "4"),
            underlyingPosition: makePosition(symbol: "NVDA", quantity: "250", quantityAvailable: "250")
        )

        // Default limit price is exact midpoint $4.25 (zero Double drift)
        XCTAssertEqual(store.midPrice, Decimal(string: "4.25"))
        XCTAssertEqual(store.draft.limitPriceText, "4.25")
        XCTAssertEqual(store.limitPriceDeltaFraction ?? 1, 0, accuracy: 0.0001)

        // Stepping limit price uses $0.01 ticks
        store.stepLimitPrice(steps: 5)
        XCTAssertEqual(store.draft.limitPriceText, "4.3")
        XCTAssertGreaterThan(store.limitPriceDeltaFraction ?? 0, 0)

        // Buy to Open Max: floor(1500 / (4.30 * 100)) = 3 contracts ($1,290 <= $1,500)
        XCTAssertEqual(store.maxContractsAvailable, 3)
        store.fillContracts(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "3")
        XCTAssertEqual(store.estimatedNotional, Decimal(1290))
        XCTAssertTrue(store.validation.canSubmit, "Buy to Open Max should pass: \(store.validation.errors)")

        // Sell to Close Max uses available long contracts (4, not 5)
        store.intent = .sellToClose
        XCTAssertEqual(store.maxContractsAvailable, 4)
        store.fillContracts(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "4")
        XCTAssertTrue(store.validation.canSubmit, "Sell to Close Max should pass: \(store.validation.errors)")

        // Sell to Open (Covered Call): 250 shares -> floor(250 / 100) = 2 contracts
        store.intent = .sellToOpen
        XCTAssertEqual(store.maxContractsAvailable, 2)
        store.fillContracts(percent: Decimal(1))
        XCTAssertEqual(store.draft.quantityText, "2")
        XCTAssertTrue(store.validation.canSubmit, "Covered Call Max should pass: \(store.validation.errors)")
    }

    func testOptionPayoffEngineStandardUSOptionCurves() {
        // Long Call: K = 200, P = 10, 2 contracts -> BE = 210, Max Loss = -2000, Max Profit = Unlimited
        let longCall = OptionPayoffSpec(
            contractType: .call,
            side: .long,
            strike: 200,
            premium: 10,
            contracts: 2,
            underlyingPrice: 205
        )
        let lcMetrics = OptionPayoffEngine.computeMetrics(for: longCall)
        XCTAssertEqual(lcMetrics.breakeven ?? 0, 210, accuracy: 0.0001)
        XCTAssertEqual(lcMetrics.maxProfit, .unlimited)
        XCTAssertEqual(lcMetrics.maxLoss, .finite(-2000))
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: longCall, at: 180), -2000, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: longCall, at: 210), 0, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: longCall, at: 225), 3000, accuracy: 0.001)

        // Short Put (CSP): K = 100, P = 4, 1 contract -> BE = 96, Max Profit = +400, Max Loss = -9600
        let shortPut = OptionPayoffSpec(
            contractType: .put,
            side: .short,
            strike: 100,
            premium: 4,
            contracts: 1,
            underlyingPrice: 102
        )
        let spMetrics = OptionPayoffEngine.computeMetrics(for: shortPut)
        XCTAssertEqual(spMetrics.breakeven ?? 0, 96, accuracy: 0.0001)
        XCTAssertEqual(spMetrics.maxProfit, .finite(400))
        XCTAssertEqual(spMetrics.maxLoss, .finite(-9600))
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: shortPut, at: 110), 400, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: shortPut, at: 96), 0, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: shortPut, at: 0), -9600, accuracy: 0.001)

        // Long Put: K = 50, P = 3, 1 contract -> BE = 47, Max Profit = +4700, Max Loss = -300
        let longPut = OptionPayoffSpec(contractType: .put, side: .long, strike: 50, premium: 3, contracts: 1)
        let lpMetrics = OptionPayoffEngine.computeMetrics(for: longPut)
        XCTAssertEqual(lpMetrics.breakeven ?? 0, 47, accuracy: 0.0001)
        XCTAssertEqual(lpMetrics.maxProfit, .finite(4700))
        XCTAssertEqual(lpMetrics.maxLoss, .finite(-300))

        // Short Call: K = 150, P = 5, 1 contract -> BE = 155, Max Profit = +500, Max Loss = Unlimited
        let shortCall = OptionPayoffSpec(contractType: .call, side: .short, strike: 150, premium: 5, contracts: 1)
        let scMetrics = OptionPayoffEngine.computeMetrics(for: shortCall)
        XCTAssertEqual(scMetrics.breakeven ?? 0, 155, accuracy: 0.0001)
        XCTAssertEqual(scMetrics.maxProfit, .finite(500))
        XCTAssertEqual(scMetrics.maxLoss, .unlimited)

        // Exact piecewise vertices include breakeven (pnl == 0) and strike
        let vertices = OptionPayoffEngine.exactVertices(spec: longCall, metrics: lcMetrics)
        XCTAssertTrue(vertices.contains { abs($0.price - 210) < 1e-4 && abs($0.pnl) < 1e-4 })
        XCTAssertTrue(vertices.contains { abs($0.price - 200) < 1e-4 })
    }
}

final class OrderPerformanceLedgerTests: XCTestCase {
    private func makeOrder(
        id: String,
        symbol: String = "AAPL",
        assetClass: String = "us_equity",
        side: String,
        positionIntent: String? = nil,
        status: String = "filled",
        quantity: String? = nil,
        filledQuantity: String,
        filledAveragePrice: String?,
        limitPrice: String? = nil,
        filledAt: String?
    ) -> AlpacaOrder {
        AlpacaOrder(
            id: id,
            clientOrderID: nil,
            createdAt: filledAt,
            updatedAt: filledAt,
            submittedAt: filledAt,
            filledAt: filledAt,
            expiredAt: nil,
            canceledAt: nil,
            failedAt: nil,
            replacedAt: nil,
            replacedBy: nil,
            replaces: nil,
            assetID: nil,
            symbol: symbol,
            assetClass: assetClass,
            quantity: quantity ?? filledQuantity,
            filledQuantity: filledQuantity,
            filledAveragePrice: filledAveragePrice,
            notional: nil,
            orderClass: nil,
            orderType: limitPrice == nil ? "market" : "limit",
            side: side,
            type: limitPrice == nil ? "market" : "limit",
            positionIntent: positionIntent,
            timeInForce: "day",
            limitPrice: limitPrice,
            stopPrice: nil,
            status: status,
            extendedHours: false,
            legs: nil,
            trailPercent: nil,
            trailPrice: nil,
            highWaterMark: nil,
            subtag: nil,
            source: nil,
            expiresAt: nil
        )
    }

    func testFIFORealizedPLAcrossMultipleBuyLotsIgnoresLivePrice() {
        let buy1 = makeOrder(
            id: "buy-1",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "5",
            filledAveragePrice: "180.00",
            filledAt: "2026-10-01T14:30:00Z"
        )
        let buy2 = makeOrder(
            id: "buy-2",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "5",
            filledAveragePrice: "190.00",
            filledAt: "2026-10-02T14:30:00Z"
        )
        let sell = makeOrder(
            id: "sell-1",
            side: "sell",
            positionIntent: "sell_to_close",
            filledQuantity: "8",
            filledAveragePrice: "200.00",
            filledAt: "2026-10-05T15:00:00Z"
        )
        let history = [sell, buy2, buy1] // Unsorted intentionally

        // Closing Sell: matches 5 @ $180 + 3 @ $190 -> cost $1,470, avgBuy $183.75, proceeds $1,600 -> +$130.00
        // Live price $999 must NOT affect realized P&L!
        let sellSnap = OrderPerformanceSnapshot.resolve(
            order: sell,
            symbolOrders: history,
            currentPrice: Decimal(999),
            currentPositionQuantity: Decimal(2)
        )
        guard case .realized(let sellMetrics) = sellSnap else {
            return XCTFail("Expected .realized for closing sell, got \(String(describing: sellSnap))")
        }
        XCTAssertFalse(sellMetrics.isShort)
        XCTAssertEqual(sellMetrics.matchedQuantity, Decimal(8))
        XCTAssertEqual(sellMetrics.avgEntryPrice, Decimal(string: "183.75"))
        XCTAssertEqual(sellMetrics.avgExitPrice, Decimal(200))
        XCTAssertEqual(sellMetrics.pnlAmount, Decimal(130))
        XCTAssertEqual(sellMetrics.pnlPercent, 130.0 / 1470.0, accuracy: 0.0001)

        // Buy #1 was fully closed by Sell -> Realized P&L (NOT unrealized vs live $999!)
        let buy1Snap = OrderPerformanceSnapshot.resolve(
            order: buy1,
            symbolOrders: history,
            currentPrice: Decimal(999),
            currentPositionQuantity: Decimal(2)
        )
        guard case .realized(let buy1Metrics) = buy1Snap else {
            return XCTFail("Expected .realized for fully-closed buy, got \(String(describing: buy1Snap))")
        }
        XCTAssertEqual(buy1Metrics.avgEntryPrice, Decimal(180))
        XCTAssertEqual(buy1Metrics.avgExitPrice, Decimal(200))
        XCTAssertEqual(buy1Metrics.pnlAmount, Decimal(100))
        XCTAssertEqual(buy1Metrics.pnlPercent, 100.0 / 900.0, accuracy: 0.0001)

        // Buy #2 was partially closed: 3 closed @ $200 (+$30 realized), 2 still open @ live $205 (+$30 unrealized)
        let buy2Snap = OrderPerformanceSnapshot.resolve(
            order: buy2,
            symbolOrders: history,
            currentPrice: Decimal(205),
            currentPositionQuantity: Decimal(2)
        )
        guard case let .mixed(realized, unrealized) = buy2Snap else {
            return XCTFail("Expected .mixed for partially-closed buy, got \(String(describing: buy2Snap))")
        }
        XCTAssertEqual(realized.matchedQuantity, Decimal(3))
        XCTAssertEqual(realized.pnlAmount, Decimal(30))
        XCTAssertEqual(unrealized?.openQuantity, Decimal(2))
        XCTAssertEqual(unrealized?.pnlAmount, Decimal(30))
        XCTAssertEqual(unrealized?.marketValue, Decimal(410))
    }

    func testOpenBuyOrderShowsUnrealizedPL() {
        let buy = makeOrder(
            id: "buy-open",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "10",
            filledAveragePrice: "100.00",
            filledAt: "2026-10-10T15:00:00Z"
        )
        let snap = OrderPerformanceSnapshot.resolve(
            order: buy,
            symbolOrders: [buy],
            currentPrice: Decimal(112),
            currentPositionQuantity: Decimal(10)
        )
        guard case .unrealized(let metrics) = snap else {
            return XCTFail("Expected .unrealized for open buy, got \(String(describing: snap))")
        }
        XCTAssertFalse(metrics.isShort)
        XCTAssertEqual(metrics.openQuantity, Decimal(10))
        XCTAssertEqual(metrics.entryPrice, Decimal(100))
        XCTAssertEqual(metrics.currentPrice, Decimal(112))
        XCTAssertEqual(metrics.pnlAmount, Decimal(120))
        XCTAssertEqual(metrics.pnlPercent, 0.12, accuracy: 0.0001)
        XCTAssertEqual(metrics.marketValue, Decimal(1120))
    }

    func testShortOpenAndBuyToCoverRealizedPL() {
        let shortOpen = makeOrder(
            id: "short-1",
            side: "sell",
            positionIntent: "sell_to_open",
            filledQuantity: "10",
            filledAveragePrice: "100.00",
            filledAt: "2026-10-01T15:00:00Z"
        )

        // Before covering: unrealized P&L at live $92 -> +$80 (+8%)
        let openShortSnap = OrderPerformanceSnapshot.resolve(
            order: shortOpen,
            symbolOrders: [shortOpen],
            currentPrice: Decimal(92),
            currentPositionQuantity: Decimal(-10)
        )
        guard case .unrealized(let openMetrics) = openShortSnap else {
            return XCTFail("Expected .unrealized for open short")
        }
        XCTAssertTrue(openMetrics.isShort)
        XCTAssertEqual(openMetrics.pnlAmount, Decimal(80))

        // After covering @ $90: realized P&L +$100 (+10%) on both orders
        let cover = makeOrder(
            id: "cover-1",
            side: "buy",
            positionIntent: "buy_to_close",
            filledQuantity: "10",
            filledAveragePrice: "90.00",
            filledAt: "2026-10-02T15:00:00Z"
        )
        let coverSnap = OrderPerformanceSnapshot.resolve(
            order: cover,
            symbolOrders: [shortOpen, cover],
            currentPrice: Decimal(150),
            currentPositionQuantity: Decimal(0)
        )
        guard case .realized(let coverMetrics) = coverSnap else {
            return XCTFail("Expected .realized for short cover")
        }
        XCTAssertTrue(coverMetrics.isShort)
        XCTAssertEqual(coverMetrics.avgEntryPrice, Decimal(100))
        XCTAssertEqual(coverMetrics.avgExitPrice, Decimal(90))
        XCTAssertEqual(coverMetrics.pnlAmount, Decimal(100))
        XCTAssertEqual(coverMetrics.pnlPercent, 0.10, accuracy: 0.0001)
    }

    func testOptionContractMultiplierAppliedToRealizedPL() {
        let buyOpt = makeOrder(
            id: "opt-buy",
            symbol: "NVDA261218C00140000",
            assetClass: "us_option",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "2",
            filledAveragePrice: "4.00",
            filledAt: "2026-10-01T15:00:00Z"
        )
        let sellOpt = makeOrder(
            id: "opt-sell",
            symbol: "NVDA261218C00140000",
            assetClass: "us_option",
            side: "sell",
            positionIntent: "sell_to_close",
            filledQuantity: "2",
            filledAveragePrice: "5.50",
            filledAt: "2026-10-03T15:00:00Z"
        )

        let snap = OrderPerformanceSnapshot.resolve(
            order: sellOpt,
            symbolOrders: [buyOpt, sellOpt],
            currentPrice: Decimal(2),
            currentPositionQuantity: Decimal(0)
        )
        guard case .realized(let metrics) = snap else {
            return XCTFail("Expected .realized for closed option trade")
        }
        // (5.50 - 4.00) * 2 contracts * 100 = +$300, cost = $800 -> +37.5%
        XCTAssertEqual(metrics.pnlAmount, Decimal(300))
        XCTAssertEqual(metrics.pnlPercent, 0.375, accuracy: 0.0001)
        XCTAssertEqual(metrics.filledNotional, Decimal(1100))
    }

    func testTruncatedHistorySeedsUnknownLotSoEarlySellsDoNotMatchLaterBuys() {
        // Window starts mid-position: 10 shares were bought before the fetched page (cost unknown).
        // In the window: buy 5 @ 200, then sell 12 @ 210. Live position: 3 shares.
        // True FIFO: the sell closes the 10 unknown shares first, then 2 of the 200 lot.
        let windowBuy = makeOrder(
            id: "window-buy",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "5",
            filledAveragePrice: "200.00",
            filledAt: "2026-10-01T15:00:00Z"
        )
        let windowSell = makeOrder(
            id: "window-sell",
            side: "sell",
            positionIntent: "sell_to_close",
            filledQuantity: "12",
            filledAveragePrice: "210.00",
            filledAt: "2026-10-02T15:00:00Z"
        )
        let history = [windowBuy, windowSell]

        let sellSnap = OrderPerformanceSnapshot.resolve(
            order: windowSell,
            symbolOrders: history,
            currentPrice: Decimal(220),
            currentPositionQuantity: Decimal(3),
            historyMayBeTruncated: true
        )
        guard case .realized(let sellMetrics) = sellSnap else {
            return XCTFail("Expected .realized for sell, got \(String(describing: sellSnap))")
        }
        // Only the 2 shares with a known cost report P&L: (210 - 200) * 2.
        XCTAssertEqual(sellMetrics.matchedQuantity, Decimal(2))
        XCTAssertEqual(sellMetrics.pnlAmount, Decimal(20))
        XCTAssertEqual(sellMetrics.avgEntryPrice, Decimal(200))

        // The window buy keeps 3 open shares -> unrealized (220 - 200) * 3 alongside its realized 2 shares.
        let buySnap = OrderPerformanceSnapshot.resolve(
            order: windowBuy,
            symbolOrders: history,
            currentPrice: Decimal(220),
            currentPositionQuantity: Decimal(3),
            historyMayBeTruncated: true
        )
        guard case .mixed(let realized, let unrealized) = buySnap else {
            return XCTFail("Expected .mixed for buy, got \(String(describing: buySnap))")
        }
        XCTAssertEqual(realized.matchedQuantity, Decimal(2))
        XCTAssertEqual(realized.pnlAmount, Decimal(20))
        XCTAssertEqual(unrealized?.openQuantity, Decimal(3))
        XCTAssertEqual(unrealized?.pnlAmount, Decimal(60))

        // Without a known live position the window cannot be anchored, so nothing is shown.
        XCTAssertNil(OrderPerformanceSnapshot.resolve(
            order: windowSell,
            symbolOrders: history,
            currentPrice: Decimal(220),
            currentPositionQuantity: nil,
            historyMayBeTruncated: true
        ))
    }

    func testTruncatedHistoryUnmatchedSellDoesNotFabricatePLOrCorruptLaterBuy() {
        // Account sold 10 shares whose original buy predates the 500-order window, then later bought 10 shares
        let orphanSell = makeOrder(
            id: "old-sell",
            side: "sell",
            positionIntent: "sell_to_close",
            filledQuantity: "10",
            filledAveragePrice: "150.00",
            filledAt: "2026-09-01T15:00:00Z"
        )
        let laterBuy = makeOrder(
            id: "new-buy",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "10",
            filledAveragePrice: "200.00",
            filledAt: "2026-10-01T15:00:00Z"
        )

        // Unmatched sell must NOT fabricate P&L against live price
        let sellSnap = OrderPerformanceSnapshot.resolve(
            order: orphanSell,
            symbolOrders: [orphanSell, laterBuy],
            currentPrice: Decimal(210),
            currentPositionQuantity: Decimal(10)
        )
        XCTAssertNil(sellSnap)

        // Later buy must NOT mistakenly cover the orphan sell; it is an open long position -> +$100 unrealized
        let buySnap = OrderPerformanceSnapshot.resolve(
            order: laterBuy,
            symbolOrders: [orphanSell, laterBuy],
            currentPrice: Decimal(210),
            currentPositionQuantity: Decimal(10)
        )
        guard case .unrealized(let buyMetrics) = buySnap else {
            return XCTFail("Expected .unrealized for later buy, got \(String(describing: buySnap))")
        }
        XCTAssertFalse(buyMetrics.isShort)
        XCTAssertEqual(buyMetrics.pnlAmount, Decimal(100))
    }

    func testOldBuyWithZeroLivePositionDoesNotShowPhantomUnrealizedPL() {
        let oldBuy = makeOrder(
            id: "stale-buy",
            side: "buy",
            positionIntent: "buy_to_open",
            filledQuantity: "10",
            filledAveragePrice: "100.00",
            filledAt: "2025-01-10T15:00:00Z"
        )
        let snap = OrderPerformanceSnapshot.resolve(
            order: oldBuy,
            symbolOrders: [oldBuy],
            currentPrice: Decimal(150),
            currentPositionQuantity: Decimal(0)
        )
        XCTAssertNil(snap)
    }

    func testWorkingLimitOrderShowsOpenPriceGap() {
        let limitBuy = makeOrder(
            id: "open-limit",
            side: "buy",
            status: "accepted",
            quantity: "5",
            filledQuantity: "0",
            filledAveragePrice: nil,
            limitPrice: "100.00",
            filledAt: nil
        )
        let snap = OrderPerformanceSnapshot.resolve(
            order: limitBuy,
            symbolOrders: [limitBuy],
            currentPrice: Decimal(105)
        )
        guard case let .openPriceGap(isLimit, targetPrice, currentPrice, gapPercent) = snap else {
            return XCTFail("Expected .openPriceGap")
        }
        XCTAssertTrue(isLimit)
        XCTAssertEqual(targetPrice, Decimal(100))
        XCTAssertEqual(currentPrice, Decimal(105))
        XCTAssertEqual(gapPercent, 0.05, accuracy: 0.0001)
    }

    func testOrderDisplayLocalizesHeldAndExtendedStatusesAndOrderClass() {
        let zh = Locale(identifier: "zh-Hans")
        let en = Locale(identifier: "en")

        XCTAssertEqual(OrderDisplay.statusText("held", locale: zh), "待触发")
        XCTAssertEqual(OrderDisplay.statusText("held", locale: en), "Held")
        XCTAssertEqual(OrderDisplay.statusText("pending_cancel", locale: zh), "撤单中")
        XCTAssertEqual(OrderDisplay.statusText("pending_replace", locale: zh), "改单中")
        XCTAssertEqual(OrderDisplay.statusText("replaced", locale: zh), "已改单")
        XCTAssertEqual(OrderDisplay.statusText("stopped", locale: zh), "已挂起")
        XCTAssertEqual(OrderDisplay.statusText("suspended", locale: zh), "已暂停")
        XCTAssertEqual(OrderDisplay.statusText("accepted_for_bidding", locale: zh), "已受理")
        XCTAssertEqual(OrderDisplay.statusText("calculated", locale: zh), "已受理")

        XCTAssertEqual(OrderDisplay.orderClassTextIfPresent("bracket", locale: zh), "止盈止损单")
        XCTAssertEqual(OrderDisplay.orderClassTextIfPresent("oco", locale: en), "OCO")
        XCTAssertEqual(OrderDisplay.orderClassTextIfPresent("oto", locale: en), "OTO")
        XCTAssertEqual(OrderDisplay.orderClassTextIfPresent("simple", locale: en), "Simple")
    }

    func testOrderBracketRoleResolvesNestedFlattenedOCOAndSimpleOrders() {
        func makeBracketOrder(
            id: String,
            side: String,
            type: String,
            status: String,
            orderClass: String?,
            positionIntent: String? = nil,
            quantity: String = "71",
            createdAt: String = "2026-11-28T16:51:00Z",
            legs: [AlpacaOrder]? = nil
        ) -> AlpacaOrder {
            AlpacaOrder(
                id: id,
                clientOrderID: nil,
                createdAt: createdAt,
                updatedAt: createdAt,
                submittedAt: createdAt,
                filledAt: status == "filled" ? createdAt : nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: "NVDA",
                assetClass: "us_equity",
                quantity: quantity,
                filledQuantity: status == "filled" ? quantity : "0",
                filledAveragePrice: status == "filled" ? "149.22" : nil,
                notional: nil,
                orderClass: orderClass,
                orderType: type,
                side: side,
                type: type,
                positionIntent: positionIntent,
                timeInForce: "gtc",
                limitPrice: type == "limit" ? "156.71" : nil,
                stopPrice: type == "stop" ? "141.77" : nil,
                status: status,
                extendedHours: false,
                legs: legs,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        }

        // 1. Flattened bracket triplet where Alpaca leaves child `orderClass` blank ("")
        let entry = makeBracketOrder(
            id: "entry-1",
            side: "buy",
            type: "limit",
            status: "filled",
            orderClass: "bracket",
            positionIntent: "buy_to_open"
        )
        let takeProfit = makeBracketOrder(
            id: "tp-1",
            side: "sell",
            type: "limit",
            status: "accepted",
            orderClass: "",
            positionIntent: "sell_to_close"
        )
        let stopLoss = makeBracketOrder(
            id: "sl-1",
            side: "sell",
            type: "stop",
            status: "held",
            orderClass: "",
            positionIntent: "sell_to_close"
        )
        let flattened = [takeProfit, entry, stopLoss]
        XCTAssertEqual(OrderBracketRole.resolve(for: entry, in: flattened), .bracketEntry)
        XCTAssertEqual(OrderBracketRole.resolve(for: takeProfit, in: flattened), .takeProfit)
        XCTAssertEqual(OrderBracketRole.resolve(for: stopLoss, in: flattened), .stopLoss)

        // 2. Flattened bracket triplet where all 3 carry `orderClass: "bracket"` and nil `positionIntent`
        let entryNoIntent = makeBracketOrder(id: "e2", side: "buy", type: "limit", status: "filled", orderClass: "bracket")
        let tpNoIntent = makeBracketOrder(id: "tp2", side: "sell", type: "limit", status: "accepted", orderClass: "bracket")
        let slNoIntent = makeBracketOrder(id: "sl2", side: "sell", type: "stop", status: "held", orderClass: "bracket")
        let noIntentGroup = [tpNoIntent, entryNoIntent, slNoIntent]
        XCTAssertEqual(OrderBracketRole.resolve(for: entryNoIntent, in: noIntentGroup), .bracketEntry)
        XCTAssertEqual(OrderBracketRole.resolve(for: tpNoIntent, in: noIntentGroup), .takeProfit)
        XCTAssertEqual(OrderBracketRole.resolve(for: slNoIntent, in: noIntentGroup), .stopLoss)

        // 3. Nested parent order (from `nested=true` detail fetch)
        let nestedParent = makeBracketOrder(
            id: "parent-nested",
            side: "buy",
            type: "limit",
            status: "filled",
            orderClass: "bracket",
            positionIntent: "buy_to_open",
            legs: [takeProfit, stopLoss]
        )
        XCTAssertEqual(OrderBracketRole.resolve(for: nestedParent, in: []), .bracketEntry)

        // 4. OCO pair
        let ocoTP = makeBracketOrder(id: "oco-tp", side: "sell", type: "limit", status: "accepted", orderClass: "oco")
        let ocoSL = makeBracketOrder(id: "oco-sl", side: "sell", type: "stop", status: "held", orderClass: "oco")
        XCTAssertEqual(OrderBracketRole.resolve(for: ocoTP, in: [ocoTP, ocoSL]), .takeProfit)
        XCTAssertEqual(OrderBracketRole.resolve(for: ocoSL, in: [ocoTP, ocoSL]), .stopLoss)

        // 5. Plain standalone orders must NOT receive bracket badges
        let plainBuy = makeBracketOrder(
            id: "plain-buy",
            side: "buy",
            type: "limit",
            status: "filled",
            orderClass: "simple",
            positionIntent: "buy_to_open",
            createdAt: "2026-11-28T17:10:00Z"
        )
        let plainSell = makeBracketOrder(
            id: "plain-sell",
            side: "sell",
            type: "limit",
            status: "accepted",
            orderClass: "simple",
            positionIntent: "sell_to_close",
            createdAt: "2026-11-28T17:10:03Z"
        )
        XCTAssertNil(OrderBracketRole.resolve(for: plainBuy, in: [plainBuy, plainSell]))
        XCTAssertNil(OrderBracketRole.resolve(for: plainSell, in: [plainBuy, plainSell]))
    }

    func testOrderActionEligibilityBlocksReplacedAndTerminalStatuses() {
        func makeOrder(
            id: String = "ord-1",
            type: String = "limit",
            status: String? = "new",
            limitPrice: String? = "105.50",
            stopPrice: String? = nil,
            notional: String? = nil,
            replacedAt: String? = nil,
            replacedBy: String? = nil,
            replaces: String? = nil
        ) -> AlpacaOrder {
            AlpacaOrder(
                id: id,
                clientOrderID: nil,
                createdAt: "2026-12-04T19:18:00Z",
                updatedAt: "2026-12-04T19:19:00Z",
                submittedAt: "2026-12-04T19:18:00Z",
                filledAt: nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: replacedAt,
                replacedBy: replacedBy,
                replaces: replaces,
                assetID: nil,
                symbol: "SNDK",
                assetClass: "us_equity",
                quantity: notional == nil ? "200" : nil,
                filledQuantity: "0",
                filledAveragePrice: nil,
                notional: notional,
                orderClass: "simple",
                orderType: type,
                side: "buy",
                type: type,
                positionIntent: nil,
                timeInForce: "day",
                limitPrice: limitPrice,
                stopPrice: stopPrice,
                status: status,
                extendedHours: false,
                legs: nil,
                trailPercent: nil,
                trailPrice: nil,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        }

        // Active statuses that support both price replacement and cancellation
        for status in ["new", "partially_filled", "held"] {
            let order = makeOrder(status: status)
            XCTAssertFalse(order.isReplaced, "status \(status) should not be marked replaced")
            XCTAssertTrue(order.supportsPriceReplacement, "status \(status) should allow price replacement")
            XCTAssertTrue(order.supportsCancellation, "status \(status) should allow cancellation")
        }

        // Terminal, pending-mutation, and unknown statuses must block both actions (fail-closed)
        for status in [
            "replaced",
            "filled",
            "canceled",
            "cancelled",
            "expired",
            "rejected",
            "failed",
            "done_for_day",
            "pending_cancel",
            "pending_replace",
            "some_future_status"
        ] {
            let order = makeOrder(status: status)
            XCTAssertFalse(order.supportsPriceReplacement, "status \(status) must not allow price replacement")
            XCTAssertFalse(order.supportsCancellation, "status \(status) must not allow cancellation")
        }
        XCTAssertTrue(makeOrder(status: "replaced").isReplaced)

        // Active-but-unreplaceable statuses allow cancellation only
        for status in ["accepted", "pending_new", "accepted_for_bidding", "stopped", "suspended", "calculated"] {
            let order = makeOrder(status: status)
            XCTAssertFalse(order.supportsPriceReplacement, "status \(status) must not allow price replacement")
            XCTAssertTrue(order.supportsCancellation, "status \(status) should allow cancellation")
        }

        // Orders already superseded by a replacement (even with stale "new" status) must block actions
        let supersededByID = makeOrder(status: "new", replacedBy: "ord-2")
        XCTAssertTrue(supersededByID.isReplaced)
        XCTAssertFalse(supersededByID.supportsPriceReplacement)
        XCTAssertFalse(supersededByID.supportsCancellation)

        let supersededByTime = makeOrder(status: "new", replacedAt: "2026-12-04T19:19:00Z")
        XCTAssertTrue(supersededByTime.isReplaced)
        XCTAssertFalse(supersededByTime.supportsPriceReplacement)
        XCTAssertFalse(supersededByTime.supportsCancellation)

        // The NEW active replacement order carries `replaces` and remains eligible
        let replacementOrder = makeOrder(id: "ord-2", status: "new", limitPrice: "105.55", replaces: "ord-1")
        XCTAssertFalse(replacementOrder.isReplaced)
        XCTAssertTrue(replacementOrder.supportsPriceReplacement)
        XCTAssertTrue(replacementOrder.supportsCancellation)

        // Market and notional orders cannot have their price replaced
        let marketOrder = makeOrder(type: "market", status: "new", limitPrice: nil)
        XCTAssertFalse(marketOrder.supportsPriceReplacement)

        let notionalOrder = makeOrder(type: "limit", status: "new", notional: "1000")
        XCTAssertFalse(notionalOrder.supportsPriceReplacement)
    }

    func testOrderPriceSteppingAndModificationDraft() {
        func makeOrder(
            symbol: String = "SNDK",
            assetClass: String = "us_equity",
            type: String = "limit",
            orderClass: String? = "simple",
            quantity: String? = "200",
            filledQuantity: String = "0",
            limitPrice: String? = "105.50",
            stopPrice: String? = nil,
            trailPrice: String? = nil,
            trailPercent: String? = nil,
            timeInForce: String? = "day",
            extendedHours: Bool = false
        ) -> AlpacaOrder {
            AlpacaOrder(
                id: "ord-mod-1",
                clientOrderID: nil,
                createdAt: "2026-12-04T19:18:00Z",
                updatedAt: "2026-12-04T19:18:00Z",
                submittedAt: "2026-12-04T19:18:00Z",
                filledAt: nil,
                expiredAt: nil,
                canceledAt: nil,
                failedAt: nil,
                replacedAt: nil,
                replacedBy: nil,
                replaces: nil,
                assetID: nil,
                symbol: symbol,
                assetClass: assetClass,
                quantity: quantity,
                filledQuantity: filledQuantity,
                filledAveragePrice: nil,
                notional: nil,
                orderClass: orderClass,
                orderType: type,
                side: "buy",
                type: type,
                positionIntent: nil,
                timeInForce: timeInForce,
                limitPrice: limitPrice,
                stopPrice: stopPrice,
                status: "new",
                extendedHours: extendedHours,
                legs: nil,
                trailPercent: trailPercent,
                trailPrice: trailPrice,
                highWaterMark: nil,
                subtag: nil,
                source: nil,
                expiresAt: nil
            )
        }

        // 1. Price stepping rules across equity (>$1, <$1, ==$1) and option ($0.01 min)
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "105.50", fallbackReference: nil, steps: 1, precision: .equity),
            "105.51"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "1", fallbackReference: nil, steps: -1, precision: .equity),
            "0.99"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "0.5000", fallbackReference: nil, steps: 1, precision: .equity),
            "0.5001"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "0.01", fallbackReference: nil, steps: -1, precision: .option),
            "0.01"
        )

        // 1b. Option prices stay whole-cent; crypto keeps sub-cent precision
        XCTAssertEqual(OrderPricePrecision.option.apiPriceText(Decimal(string: "0.425")!), "0.43")
        XCTAssertEqual(OrderPricePrecision.option.sanitize("0.4251"), "0.42")
        XCTAssertEqual(OrderPricePrecision.option.sanitize("12345"), "1234")
        XCTAssertEqual(OptionTradeStore.sanitizeLimitPriceText("12345.678"), "1234.67")
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "0.42", fallbackReference: nil, steps: 1, precision: .option),
            "0.43"
        )
        XCTAssertEqual(OrderPricePrecision.crypto.sanitize("0,0000123456789"), "0.000012345")
        XCTAssertEqual(OrderPricePrecision.crypto.apiPriceText(Decimal(string: "0.00001234")!), "0.00001234")
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "0.00001234", fallbackReference: nil, steps: 1, precision: .crypto),
            "0.000012341"
        )
        XCTAssertEqual(
            OrderPriceStepping.stepPrice(currentText: "100000", fallbackReference: nil, steps: -1, precision: .crypto),
            "99990"
        )

        // 2. Equivalent decimal formatting does not count as a change
        let equityDraft = OrderModificationDraft(order: makeOrder(), field: .limitPrice)
        XCTAssertFalse(equityDraft.hasChanges(priceText: "105.5", quantityText: "200.0", timeInForce: .day))
        XCTAssertNil(equityDraft.makeReplaceRequest(priceText: "105.5", quantityText: "200", timeInForce: .day))

        // 3. Price-only / qty-only / TIF-only / combined diffs
        let priceOnly = equityDraft.makeReplaceRequest(priceText: "106.00", quantityText: "200", timeInForce: .day)
        XCTAssertEqual(priceOnly?.limit_price, "106")
        XCTAssertNil(priceOnly?.qty)
        XCTAssertNil(priceOnly?.time_in_force)

        let qtyOnly = equityDraft.makeReplaceRequest(priceText: "105.50", quantityText: "250", timeInForce: .day)
        XCTAssertNil(qtyOnly?.limit_price)
        XCTAssertEqual(qtyOnly?.qty, "250")
        XCTAssertNil(qtyOnly?.time_in_force)

        let tifOnly = equityDraft.makeReplaceRequest(priceText: "105.50", quantityText: "200", timeInForce: .gtc)
        XCTAssertNil(tifOnly?.limit_price)
        XCTAssertNil(tifOnly?.qty)
        XCTAssertEqual(tifOnly?.time_in_force, "gtc")

        let combined = equityDraft.makeReplaceRequest(priceText: "106.25", quantityText: "300", timeInForce: .gtc)
        XCTAssertEqual(combined?.limit_price, "106.25")
        XCTAssertEqual(combined?.qty, "300")
        XCTAssertEqual(combined?.time_in_force, "gtc")

        // 4. Partially filled order blocks qty <= filledQuantity
        let partialOrder = makeOrder(quantity: "200", filledQuantity: "50")
        let partialDraft = OrderModificationDraft(order: partialOrder, field: .limitPrice)
        XCTAssertNotNil(
            partialDraft.validationError(
                priceText: "105.50",
                quantityText: "50",
                timeInForce: .day,
                locale: Locale(identifier: "en")
            )
        )
        XCTAssertNil(
            partialDraft.validationError(
                priceText: "105.50",
                quantityText: "51",
                timeInForce: .day,
                locale: Locale(identifier: "en")
            )
        )

        // 5. Option order locks TIF editing and rejects fractional contracts
        let optionOrder = makeOrder(
            symbol: "AAPL261218C00200000",
            assetClass: "us_option",
            quantity: "2",
            limitPrice: "4.20"
        )
        let optionDraft = OrderModificationDraft(order: optionOrder, field: .limitPrice)
        XCTAssertTrue(optionDraft.isOption)
        XCTAssertFalse(optionDraft.supportsTimeInForceEditing)
        XCTAssertEqual(optionDraft.maxQuantityFractionDigits(allowsFractionalShares: true, timeInForce: .day), 0)
        XCTAssertNotNil(
            optionDraft.validationError(
                priceText: "4.20",
                quantityText: "1.5",
                timeInForce: .day,
                locale: Locale(identifier: "en")
            )
        )

        // 6. Extended-hours order locks TIF editing; equity GTC rejects fractional shares
        let extendedOrder = makeOrder(extendedHours: true)
        let extendedDraft = OrderModificationDraft(order: extendedOrder, field: .limitPrice)
        XCTAssertFalse(extendedDraft.supportsTimeInForceEditing)

        let fractionalOrder = makeOrder(quantity: "1.5")
        let fractionalDraft = OrderModificationDraft(order: fractionalOrder, field: .limitPrice)
        XCTAssertNotNil(
            fractionalDraft.validationError(
                priceText: "105.50",
                quantityText: "1.5",
                timeInForce: .gtc,
                locale: Locale(identifier: "en")
            )
        )

        // 6b. Crypto keeps its GTC time in force, allows 9 qty decimals and large quantities
        let cryptoOrder = makeOrder(
            symbol: "SHIB/USD",
            assetClass: "crypto",
            quantity: "50000000",
            limitPrice: "0.00001234",
            timeInForce: "gtc"
        )
        let cryptoDraft = OrderModificationDraft(order: cryptoOrder, field: .limitPrice)
        XCTAssertTrue(cryptoDraft.isCrypto)
        XCTAssertEqual(cryptoDraft.pricePrecision, .crypto)
        XCTAssertFalse(cryptoDraft.supportsTimeInForceEditing)
        XCTAssertEqual(cryptoDraft.maxQuantityFractionDigits(allowsFractionalShares: false, timeInForce: .gtc), 9)
        XCTAssertGreaterThanOrEqual(cryptoDraft.maxQuantityIntegerDigits, 8)
        let cryptoPrice = cryptoDraft.makeReplaceRequest(
            priceText: "0.00001300",
            quantityText: "50000000",
            timeInForce: .day
        )
        XCTAssertEqual(cryptoPrice?.limit_price, "0.000013")
        XCTAssertNil(cryptoPrice?.time_in_force, "Crypto orders must never be switched to DAY")

        // 6c. Bracket / OCO / OTO legs edit price only
        for orderClass in ["bracket", "oco", "oto"] {
            let legDraft = OrderModificationDraft(order: makeOrder(orderClass: orderClass), field: .limitPrice)
            XCTAssertTrue(legDraft.isMultiLegOrder)
            XCTAssertFalse(legDraft.supportsQuantityEditing, "\(orderClass) legs must not edit qty")
            XCTAssertNil(legDraft.makeReplaceRequest(priceText: "105.50", quantityText: "100", timeInForce: .day))
            XCTAssertEqual(
                legDraft.makeReplaceRequest(priceText: "106", quantityText: "100", timeInForce: .day)?.qty,
                nil
            )
        }

        // 7. Trailing percent order disables Bid/Mid/Ask book chips
        let trailOrder = makeOrder(
            type: "trailing_stop",
            limitPrice: nil,
            trailPercent: "2.5",
            timeInForce: "gtc"
        )
        let trailDraft = OrderModificationDraft(order: trailOrder, field: .trail)
        XCTAssertTrue(trailDraft.isTrailingPercent)
        XCTAssertFalse(trailDraft.showsBookChips)
    }
}

@MainActor
private final class ScriptedOrderLimitsSession: BrokerSession {
    private(set) var callCount = 0
    private var responses: [Decimal: BrokerOrderLimits] = [:]
    private var gatedPrices: Set<Decimal> = []
    private var gateContinuations: [CheckedContinuation<Void, Never>] = []
    private var failure: Error?

    func setResponse(_ limits: BrokerOrderLimits, forPrice price: Decimal, gated: Bool) {
        responses[price] = limits
        if gated {
            gatedPrices.insert(price)
        } else {
            gatedPrices.remove(price)
        }
    }

    func setFailure(_ error: Error?) {
        failure = error
    }

    func releaseGate() {
        let pending = gateContinuations
        gateContinuations.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }

    func orderLimits(symbol: String, side: OrderSide, price: Decimal) async throws -> BrokerOrderLimits {
        callCount += 1
        let capturedResponse = responses[price] ?? BrokerOrderLimits()
        if gatedPrices.remove(price) != nil {
            await withCheckedContinuation { continuation in
                gateContinuations.append(continuation)
            }
        }
        if let failure {
            throw failure
        }
        return capturedResponse
    }
}
