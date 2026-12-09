import SwiftUI
import XCTest
@testable import vicu

final class OptionStrategyTests: XCTestCase {
    private func leg(
        _ right: OptionRight,
        _ strike: Decimal,
        on underlying: String = "AAPL",
        exp: Int = 20270115,
        qty: Decimal,
        cost: Decimal? = 1,
        price: Decimal? = 1
    ) -> OptionStrategyLegInput {
        OptionStrategyLegInput(
            symbol: "\(underlying)-\(exp)-\(right.rawValue)-\(strike)",
            underlying: underlying,
            right: right,
            strike: strike,
            expiration: exp,
            quantity: qty,
            averageCost: cost,
            price: price
        )
    }

    private func assertBound(
        _ bound: OptionPayoffBound,
        _ expected: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .finite(let value) = bound else {
            return XCTFail("Expected a finite bound", file: file, line: line)
        }
        XCTAssertEqual(value, expected, accuracy: 0.001, file: file, line: line)
    }

    private func kinds(_ inputs: [OptionStrategyLegInput]) -> [OptionStrategyKind] {
        OptionStrategyMatcher.groups(for: inputs).map(\.kind)
    }

    // MARK: - OCC symbols

    func testParsesOCCSymbol() throws {
        let contract = try XCTUnwrap(OCCOptionSymbol(" aapl270115c00200000 "))
        XCTAssertEqual(contract.symbol, "AAPL270115C00200000")
        XCTAssertEqual(contract.underlying, "AAPL")
        XCTAssertEqual(contract.right, .call)
        XCTAssertEqual(contract.strike, 200)
        XCTAssertEqual(contract.expiration, 20270115)

        let fractional = try XCTUnwrap(OCCOptionSymbol("BRK.B261218P00187500"))
        XCTAssertEqual(fractional.underlying, "BRK.B")
        XCTAssertEqual(fractional.right, .put)
        XCTAssertEqual(fractional.strike, Decimal(string: "187.5"))
    }

    func testRejectsMalformedSymbols() {
        XCTAssertNil(OCCOptionSymbol("AAPL"))
        XCTAssertNil(OCCOptionSymbol("AAPL270115X00200000"))
        XCTAssertNil(OCCOptionSymbol("AAPL271315C00200000"))
        XCTAssertNil(OCCOptionSymbol("270115C00200000"))
    }

    // MARK: - Recognition

    func testSingleLegs() {
        XCTAssertEqual(kinds([leg(.call, 200, qty: 1)]), [.longCall])
        XCTAssertEqual(kinds([leg(.call, 200, qty: -1)]), [.shortCall])
        XCTAssertEqual(kinds([leg(.put, 200, qty: 3)]), [.longPut])
        XCTAssertEqual(kinds([leg(.put, 200, qty: -3)]), [.shortPut])
    }

    func testVerticalSpreads() {
        XCTAssertEqual(kinds([leg(.call, 140, qty: 3), leg(.call, 150, qty: -3)]), [.bullCallSpread])
        XCTAssertEqual(kinds([leg(.call, 140, qty: -1), leg(.call, 150, qty: 1)]), [.bearCallSpread])
        XCTAssertEqual(kinds([leg(.put, 190, qty: 1), leg(.put, 180, qty: -1)]), [.bearPutSpread])
        XCTAssertEqual(kinds([leg(.put, 190, qty: -1), leg(.put, 180, qty: 1)]), [.bullPutSpread])
    }

    func testIronCondorAndButterfly() {
        let condor = OptionStrategyMatcher.groups(for: [
            leg(.put, 190, qty: -2), leg(.put, 185, qty: 2),
            leg(.call, 210, qty: -2), leg(.call, 215, qty: 2)
        ])
        XCTAssertEqual(condor.map(\.kind), [.ironCondor])
        XCTAssertEqual(condor.first?.units, 2)
        XCTAssertEqual(condor.first?.legs.map(\.input.strike), [185, 190, 210, 215])

        XCTAssertEqual(
            kinds([leg(.put, 200, qty: -1), leg(.put, 190, qty: 1), leg(.call, 200, qty: -1), leg(.call, 210, qty: 1)]),
            [.ironButterfly]
        )
        XCTAssertEqual(
            kinds([leg(.put, 190, qty: 1), leg(.put, 185, qty: -1), leg(.call, 210, qty: 1), leg(.call, 215, qty: -1)]),
            [.reverseIronCondor]
        )
    }

    func testButterflyAndCondor() {
        XCTAssertEqual(
            kinds([leg(.call, 190, qty: 1), leg(.call, 200, qty: -2), leg(.call, 210, qty: 1)]),
            [.butterfly]
        )
        XCTAssertEqual(
            kinds([leg(.put, 180, qty: 1), leg(.put, 190, qty: -1), leg(.put, 200, qty: -1), leg(.put, 210, qty: 1)]),
            [.condor]
        )
    }

    func testCalendarAndDiagonal() {
        XCTAssertEqual(
            kinds([leg(.put, 400, exp: 20261218, qty: -1), leg(.put, 400, exp: 20270115, qty: 1)]),
            [.calendarSpread]
        )
        XCTAssertEqual(
            kinds([leg(.call, 410, exp: 20261218, qty: -1), leg(.call, 400, exp: 20270115, qty: 1)]),
            [.diagonalSpread]
        )
    }

    func testShortFarDatedLegIsNotGroupedAsCalendar() {
        // The long leg expires first, leaving the short one uncovered: two separate positions.
        XCTAssertEqual(
            Set(kinds([leg(.put, 400, exp: 20261218, qty: 1), leg(.put, 400, exp: 20270115, qty: -1)])),
            [.longPut, .shortPut]
        )
    }

    func testStraddleAndStrangle() {
        XCTAssertEqual(kinds([leg(.put, 200, qty: 1), leg(.call, 200, qty: 1)]), [.longStraddle])
        XCTAssertEqual(kinds([leg(.put, 200, qty: -1), leg(.call, 200, qty: -1)]), [.shortStraddle])
        XCTAssertEqual(kinds([leg(.put, 190, qty: 1), leg(.call, 210, qty: 1)]), [.longStrangle])
        XCTAssertEqual(kinds([leg(.put, 190, qty: -1), leg(.call, 210, qty: -1)]), [.shortStrangle])
    }

    // MARK: - Conservatism

    func testUnevenQuantitiesLeaveARemainder() {
        // Three long, two short: two spreads and one long call left alone.
        let groups = OptionStrategyMatcher.groups(for: [leg(.call, 140, qty: 3), leg(.call, 150, qty: -2)])
        XCTAssertEqual(groups.count, 2)

        let spread = groups.first { $0.kind == .bullCallSpread }
        XCTAssertEqual(spread?.units, 2)
        XCTAssertEqual(spread?.legs.map(\.quantity), [2, -2])

        let single = groups.first { $0.kind == .longCall }
        XCTAssertEqual(single?.legs.map(\.quantity), [1])
    }

    func testRatioSpreadKeepsTheUncoveredShortVisible() {
        // One long against two short: a spread plus a short call that nothing covers.
        XCTAssertEqual(
            Set(kinds([leg(.call, 100, qty: 1), leg(.call, 110, qty: -2)])),
            [.bullCallSpread, .shortCall]
        )
    }

    func testDefinedRiskWinsOverStrangle() {
        // Short put, short call and a long call wing: the call side is a spread, the put is naked.
        XCTAssertEqual(
            Set(kinds([leg(.put, 190, qty: -1), leg(.call, 210, qty: -1), leg(.call, 215, qty: 1)])),
            [.bearCallSpread, .shortPut]
        )
    }

    func testUnderlyingsAndExpirationsNeverMix() {
        XCTAssertEqual(
            Set(kinds([leg(.call, 140, on: "AAPL", qty: 1), leg(.call, 150, on: "MSFT", qty: -1)])),
            [.longCall, .shortCall]
        )
        XCTAssertEqual(
            Set(kinds([leg(.put, 190, exp: 20261218, qty: 1), leg(.call, 210, exp: 20270115, qty: 1)])),
            [.longPut, .longCall]
        )
    }

    func testFractionalQuantityStaysSingle() {
        XCTAssertEqual(
            Set(kinds([leg(.call, 140, qty: Decimal(string: "1.5")!), leg(.call, 150, qty: -1)])),
            [.longCall, .shortCall]
        )
    }

    func testResultDoesNotDependOnInputOrder() {
        let inputs = [
            leg(.put, 190, qty: -2), leg(.put, 185, qty: 2), leg(.call, 210, qty: -2), leg(.call, 215, qty: 2),
            leg(.call, 140, on: "NVDA", qty: 3), leg(.call, 150, on: "NVDA", qty: -3),
            leg(.put, 400, on: "TSLA", exp: 20261218, qty: -1), leg(.put, 400, on: "TSLA", exp: 20270115, qty: 1)
        ]
        let forward = OptionStrategyMatcher.groups(for: inputs)
        let backward = OptionStrategyMatcher.groups(for: inputs.reversed())
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.map(\.kind), [.ironCondor, .bullCallSpread, .calendarSpread])
    }

    func testEveryContractIsAccountedForExactlyOnce() {
        let inputs = [
            leg(.put, 190, qty: -3), leg(.put, 185, qty: 2), leg(.call, 210, qty: -2), leg(.call, 215, qty: 5),
            leg(.call, 220, qty: -1), leg(.put, 200, exp: 20270219, qty: 4)
        ]
        var totals: [String: Decimal] = [:]
        for group in OptionStrategyMatcher.groups(for: inputs) {
            for leg in group.legs {
                totals[leg.input.symbol, default: 0] += leg.quantity
            }
        }
        for input in inputs {
            XCTAssertEqual(totals[input.symbol], input.quantity, input.symbol)
        }
    }

    // MARK: - Money

    func testIronCondorCreditAndProfitLoss() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.put, 190, qty: -2, cost: Decimal(string: "2.10"), price: Decimal(string: "1.85")),
            leg(.put, 185, qty: 2, cost: Decimal(string: "1.05"), price: Decimal(string: "0.92")),
            leg(.call, 210, qty: -2, cost: Decimal(string: "2.05"), price: Decimal(string: "1.60")),
            leg(.call, 215, qty: 2, cost: Decimal(string: "1.13"), price: Decimal(string: "0.71"))
        ]).first)

        XCTAssertEqual(group.netCost, -394)
        XCTAssertEqual(group.marketValue, -364)
        XCTAssertEqual(group.unrealizedProfitLoss, 30)
        XCTAssertEqual(group.unrealizedProfitLossRatio, Decimal(30) / Decimal(394))
        XCTAssertEqual(group.legs.map(\.unrealizedProfitLoss), [-26, 50, 90, -84])
    }

    func testMissingCostLeavesProfitLossUnknown() throws {
        let missingCost = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.call, 140, qty: 1, cost: nil), leg(.call, 150, qty: -1)
        ]).first)
        XCTAssertNil(missingCost.netCost)
        XCTAssertNil(missingCost.unrealizedProfitLoss)
        XCTAssertNil(missingCost.unrealizedProfitLossRatio)
        XCTAssertNil(OptionStrategyDisplay.payoffSpec(missingCost, underlyingPrice: nil))

        let missingPrice = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.call, 140, qty: 1, cost: 2, price: nil), leg(.call, 150, qty: -1, cost: 1, price: 1)
        ]).first)
        XCTAssertEqual(missingPrice.netCost, 100)
        XCTAssertNil(missingPrice.marketValue)
        XCTAssertNil(missingPrice.unrealizedProfitLoss)
        XCTAssertNil(missingPrice.unrealizedProfitLossRatio)
    }

    // MARK: - Payoff

    func testIronCondorPayoff() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.put, 190, qty: -2, cost: Decimal(string: "2.10")),
            leg(.put, 185, qty: 2, cost: Decimal(string: "1.05")),
            leg(.call, 210, qty: -2, cost: Decimal(string: "2.05")),
            leg(.call, 215, qty: 2, cost: Decimal(string: "1.13"))
        ]).first)
        let spec = try XCTUnwrap(OptionStrategyDisplay.payoffSpec(group, underlyingPrice: 201.34))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)

        guard case .finite(let maxProfit) = metrics.maxProfit, case .finite(let maxLoss) = metrics.maxLoss else {
            return XCTFail("An iron condor has bounded profit and loss")
        }
        XCTAssertEqual(maxProfit, 394, accuracy: 0.001)
        XCTAssertEqual(maxLoss, -606, accuracy: 0.001)
        XCTAssertEqual(metrics.breakevens.count, 2)
        XCTAssertEqual(metrics.breakevens[0], 188.03, accuracy: 0.001)
        XCTAssertEqual(metrics.breakevens[1], 211.97, accuracy: 0.001)
        XCTAssertEqual(metrics.spotPnL ?? 0, 394, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: spec, at: 150), -606, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: spec, at: 260), -606, accuracy: 0.001)

        let vertices = OptionPayoffEngine.exactVertices(spec: spec, metrics: metrics)
        for strike in [185.0, 190, 210, 215] {
            XCTAssertTrue(vertices.contains { abs($0.price - strike) < 1e-6 }, "missing kink at \(strike)")
        }
    }

    func testDebitSpreadAndStraddlePayoffs() {
        // Bull call 140/150 for a 3.30 debit, three times.
        let spread = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(contractType: .call, side: .long, strike: 140, premium: 6.20),
                OptionPayoffLeg(contractType: .call, side: .short, strike: 150, premium: 2.90)
            ],
            contracts: 3
        )
        let spreadMetrics = OptionPayoffEngine.computeMetrics(for: spread)
        assertBound(spreadMetrics.maxProfit, 2010)
        assertBound(spreadMetrics.maxLoss, -990)
        XCTAssertEqual(spreadMetrics.breakevens.count, 1)
        XCTAssertEqual(spreadMetrics.breakevens[0], 143.30, accuracy: 0.001)

        // Long straddle at 100 for 8: unlimited upside, breakevens at 92 and 108.
        let straddle = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(contractType: .put, side: .long, strike: 100, premium: 3),
                OptionPayoffLeg(contractType: .call, side: .long, strike: 100, premium: 5)
            ],
            contracts: 1
        )
        let straddleMetrics = OptionPayoffEngine.computeMetrics(for: straddle)
        XCTAssertEqual(straddleMetrics.maxProfit, .unlimited)
        assertBound(straddleMetrics.maxLoss, -800)
        XCTAssertEqual(straddleMetrics.breakevens.count, 2)
        XCTAssertEqual(straddleMetrics.breakevens[0], 92, accuracy: 0.001)
        XCTAssertEqual(straddleMetrics.breakevens[1], 108, accuracy: 0.001)

        // Butterfly 190/200/210 for 2: body counts twice.
        let butterfly = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(contractType: .call, side: .long, strike: 190, premium: 12),
                OptionPayoffLeg(contractType: .call, side: .short, strike: 200, premium: 6, ratio: 2),
                OptionPayoffLeg(contractType: .call, side: .long, strike: 210, premium: 2)
            ],
            contracts: 1
        )
        let butterflyMetrics = OptionPayoffEngine.computeMetrics(for: butterfly)
        assertBound(butterflyMetrics.maxProfit, 800)
        assertBound(butterflyMetrics.maxLoss, -200)
        XCTAssertEqual(butterflyMetrics.breakevens.count, 2)
        XCTAssertEqual(butterflyMetrics.breakevens[0], 192, accuracy: 0.001)
        XCTAssertEqual(butterflyMetrics.breakevens[1], 208, accuracy: 0.001)
    }

    func testCalendarHasNoExpirationPayoff() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.put, 400, exp: 20261218, qty: -1), leg(.put, 400, exp: 20270115, qty: 1)
        ]).first)
        XCTAssertNil(OptionStrategyDisplay.payoffSpec(group, underlyingPrice: 400))
    }

    // MARK: - Shares

    private func shares(
        _ quantity: Decimal,
        on underlying: String = "AAPL",
        cost: Decimal? = 100,
        price: Decimal? = 100
    ) -> OptionStrategyStockInput {
        OptionStrategyStockInput(underlying: underlying, quantity: quantity, averageCost: cost, price: price)
    }

    private func kinds(_ inputs: [OptionStrategyLegInput], stocks: [OptionStrategyStockInput]) -> [OptionStrategyKind] {
        OptionStrategyMatcher.groups(for: inputs, stocks: stocks).map(\.kind)
    }

    func testSharesTurnSingleLegsIntoCoveredStrategies() {
        XCTAssertEqual(kinds([leg(.call, 210, qty: -1)], stocks: [shares(100)]), [.coveredCall])
        XCTAssertEqual(kinds([leg(.put, 190, qty: 1)], stocks: [shares(100)]), [.protectivePut])
        XCTAssertEqual(
            kinds([leg(.put, 190, qty: 2), leg(.call, 210, qty: -2)], stocks: [shares(200)]),
            [.collar]
        )
    }

    func testSharesCoverOnlyWholeLots() throws {
        // 250 shares stand behind two calls; the third call is naked and stays visible.
        let groups = OptionStrategyMatcher.groups(for: [leg(.call, 210, qty: -3)], stocks: [shares(250)])
        XCTAssertEqual(Set(groups.map(\.kind)), [.coveredCall, .shortCall])

        let covered = try XCTUnwrap(groups.first { $0.kind == .coveredCall })
        XCTAssertEqual(covered.units, 2)
        XCTAssertEqual(covered.stock?.shares, 200)
        XCTAssertEqual(covered.legs.map(\.quantity), [-2])
        XCTAssertEqual(groups.first { $0.kind == .shortCall }?.legs.map(\.quantity), [-1])

        // Fewer than a hundred shares cover nothing.
        XCTAssertEqual(kinds([leg(.call, 210, qty: -1)], stocks: [shares(99)]), [.shortCall])
    }

    func testOptionsCoverEachOtherBeforeSharesDo() {
        // The long call already caps the short one, so the shares are left out of it.
        XCTAssertEqual(
            kinds([leg(.call, 210, qty: -1), leg(.call, 215, qty: 1)], stocks: [shares(100)]),
            [.bearCallSpread]
        )
        // Shares cover the call of a short strangle; the put is still naked.
        XCTAssertEqual(
            Set(kinds([leg(.put, 190, qty: -1), leg(.call, 210, qty: -1)], stocks: [shares(100)])),
            [.coveredCall, .shortPut]
        )
    }

    func testSharesOfAnotherUnderlyingOrShortSharesAreIgnored() {
        XCTAssertEqual(kinds([leg(.call, 210, qty: -1)], stocks: [shares(100, on: "MSFT")]), [.shortCall])
        XCTAssertEqual(kinds([leg(.call, 210, qty: -1)], stocks: [shares(-100)]), [.shortCall])
    }

    func testOneLotIsNeverPromisedTwice() {
        // One hundred shares: the collar takes them, the second call has nothing behind it.
        XCTAssertEqual(
            Set(kinds(
                [leg(.put, 190, qty: 1), leg(.call, 210, qty: -1), leg(.call, 220, qty: -1)],
                stocks: [shares(100)]
            )),
            [.collar, .shortCall]
        )
    }

    func testCoveredCallMoneyAndPayoff() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(
            for: [leg(.call, 210, qty: -1, cost: Decimal(string: "2.05"), price: Decimal(string: "1.60"))],
            stocks: [shares(250, cost: Decimal(string: "189.20"), price: Decimal(string: "201.34"))]
        ).first)

        // Only the hundred covered shares count, not all 250.
        XCTAssertEqual(group.stock?.unrealizedProfitLoss, 1214)
        XCTAssertEqual(group.netCost, 18715)
        XCTAssertEqual(group.unrealizedProfitLoss, 1259)

        let spec = try XCTUnwrap(OptionStrategyDisplay.payoffSpec(group, underlyingPrice: nil))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)
        assertBound(metrics.maxProfit, 2285)
        assertBound(metrics.maxLoss, -18715)
        XCTAssertEqual(metrics.breakevens.count, 1)
        XCTAssertEqual(metrics.breakevens[0], 187.15, accuracy: 0.001)
        XCTAssertEqual(OptionPayoffEngine.expirationPnL(spec: spec, at: 300), 2285, accuracy: 0.001)
    }

    func testProtectivePutAndCollarPayoffs() throws {
        let put = try XCTUnwrap(OptionStrategyMatcher.groups(
            for: [leg(.put, 420, qty: 1, cost: Decimal(string: "9.80"))],
            stocks: [shares(100, cost: 432)]
        ).first)
        let putMetrics = OptionPayoffEngine.computeMetrics(
            for: try XCTUnwrap(OptionStrategyDisplay.payoffSpec(put, underlyingPrice: nil))
        )
        XCTAssertEqual(putMetrics.maxProfit, .unlimited)
        assertBound(putMetrics.maxLoss, -2180)
        XCTAssertEqual(putMetrics.breakevens.first ?? 0, 441.80, accuracy: 0.001)

        let collar = try XCTUnwrap(OptionStrategyMatcher.groups(
            for: [
                leg(.put, 130, qty: 2, cost: Decimal(string: "3.10")),
                leg(.call, 160, qty: -2, cost: Decimal(string: "2.80"))
            ],
            stocks: [shares(200, cost: 138)]
        ).first)
        XCTAssertEqual(collar.netCost, 27660)
        let collarMetrics = OptionPayoffEngine.computeMetrics(
            for: try XCTUnwrap(OptionStrategyDisplay.payoffSpec(collar, underlyingPrice: nil))
        )
        assertBound(collarMetrics.maxProfit, 4340)
        assertBound(collarMetrics.maxLoss, -1660)
        XCTAssertEqual(collarMetrics.breakevens.first ?? 0, 138.30, accuracy: 0.001)
    }

    // MARK: - List

    func testListKeepsWholeSinglesAsPlainPositions() {
        func position(
            _ symbol: String,
            qty: String,
            side: String,
            avg: String = "1.00",
            cur: String = "1.20"
        ) -> Holding {
            Holding(
                assetID: nil, symbol: symbol, exchange: nil, assetClass: "us_option", assetMarginable: nil,
                quantity: qty, quantityAvailable: qty, averageEntryPrice: avg, side: side,
                marketValue: nil, costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil,
                unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: cur,
                lastDayPrice: nil, changeToday: nil
            )
        }

        let items = OptionPositionListItem.items(for: [
            position("NVDA270219C00140000", qty: "3", side: "long", avg: "1.00", cur: "1.60"),
            position("NVDA270219C00150000", qty: "-3", side: "short", avg: "0.60", cur: "0.90"),
            position("MSFT270319C00450000", qty: "1", side: "long"),
            position("NOT-AN-OPTION", qty: "1", side: "long")
        ])

        XCTAssertEqual(items.count, 3)
        guard case .position(let single) = items[0] else {
            return XCTFail("A lone contract stays a plain position")
        }
        XCTAssertEqual(single.symbol, "MSFT270319C00450000")
        guard case .strategy(let group, _) = items[1] else {
            return XCTFail("The two NVDA calls form a spread")
        }
        XCTAssertEqual(group.kind, .bullCallSpread)
        XCTAssertEqual(group.units, 3)
        XCTAssertEqual(group.unrealizedProfitLoss, 90)
        guard case .position(let unreadable) = items[2] else {
            return XCTFail("An unreadable symbol is still listed")
        }
        XCTAssertEqual(unreadable.symbol, "NOT-AN-OPTION")
    }

    // MARK: - Regressions & Edge Cases

    func testReverseIronButterflyRecognitionAndPayoff() throws {
        let group = try XCTUnwrap(OptionStrategyMatcher.groups(for: [
            leg(.put, 190, qty: -1, cost: Decimal(string: "1.50")),
            leg(.put, 200, qty: 1, cost: Decimal(string: "4.00")),
            leg(.call, 200, qty: 1, cost: Decimal(string: "4.50")),
            leg(.call, 210, qty: -1, cost: Decimal(string: "1.80"))
        ]).first)

        XCTAssertEqual(group.kind, .reverseIronButterfly)
        XCTAssertEqual(group.units, 1)
        XCTAssertEqual(group.legs.map(\.input.strike), [190, 200, 200, 210])
        XCTAssertEqual(group.netCost, 520)

        let spec = try XCTUnwrap(OptionStrategyDisplay.payoffSpec(group, underlyingPrice: 200))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)
        assertBound(metrics.maxProfit, 480)
        assertBound(metrics.maxLoss, -520)
        XCTAssertEqual(metrics.breakevens.count, 2)
        XCTAssertEqual(metrics.breakevens[0], 194.80, accuracy: 0.001)
        XCTAssertEqual(metrics.breakevens[1], 205.20, accuracy: 0.001)
    }

    func testCalendarOrDiagonalLatestShortFirstPreventsNakedShort() {
        // Naive greedy matching by smallest strike diff pairs (200 Nov -1, 200 Feb +1),
        // stranding 210 Jan -1 uncovered because 205 Dec +1 expires before Jan.
        let groups = OptionStrategyMatcher.groups(for: [
            leg(.call, 200, exp: 20261120, qty: -1),
            leg(.call, 205, exp: 20261218, qty: 1),
            leg(.call, 210, exp: 20270115, qty: -1),
            leg(.call, 200, exp: 20270219, qty: 1)
        ])

        XCTAssertEqual(groups.count, 2)
        XCTAssertTrue(groups.allSatisfy { $0.kind == .diagonalSpread })
        XCTAssertFalse(groups.contains { $0.kind == .shortCall })
    }

    func testMixedMultipliersConserveSharesAndNeverMixAcrossLegs() throws {
        func multLeg(
            _ right: OptionRight,
            _ strike: Decimal,
            exp: Int,
            qty: Decimal,
            multiplier: Decimal
        ) -> OptionStrategyLegInput {
            OptionStrategyLegInput(
                symbol: "AAPL-\(exp)-\(right.rawValue)-\(strike)-\(multiplier)",
                underlying: "AAPL",
                right: right,
                strike: strike,
                expiration: exp,
                quantity: qty,
                averageCost: 1,
                price: 1,
                multiplier: multiplier
            )
        }

        // 100 shares, a 10-multiplier mini call (earlier expiry), and a 100-multiplier short call.
        let groups = OptionStrategyMatcher.groups(
            for: [
                multLeg(.call, 200, exp: 20261218, qty: 1, multiplier: 10),
                multLeg(.call, 210, exp: 20270115, qty: -5, multiplier: 100),
                multLeg(.call, 220, exp: 20270115, qty: 1, multiplier: 10)
            ],
            stocks: [shares(100)]
        )

        let totalAssignedShares = groups.compactMap(\.stock?.shares).reduce(Decimal.zero, +)
        XCTAssertLessThanOrEqual(totalAssignedShares, 100)
        let covered = try XCTUnwrap(groups.first { $0.kind == .coveredCall })
        XCTAssertEqual(covered.units, 1)
        XCTAssertEqual(covered.stock?.shares, 100)
        XCTAssertEqual(groups.first { $0.kind == .shortCall }?.legs.first?.quantity, -4)
        // The 10-multiplier 220C must not form a spread with the 100-multiplier 210C.
        XCTAssertFalse(groups.contains { $0.kind == .bearCallSpread })
    }

    func testDuplicateContractAndStockInputsMergeDeterministicallyWithUniqueIDs() {
        let forwardInputs = [
            leg(.call, 190, qty: 1, cost: 10, price: 12),
            leg(.call, 200, qty: -1, cost: 5, price: 6),
            leg(.call, 200, qty: -1, cost: 7, price: 6),
            leg(.call, 210, qty: 1, cost: 2, price: 3)
        ]
        let forwardStocks = [shares(50, cost: 180, price: 195), shares(50, cost: 190, price: 195)]

        let forward = OptionStrategyMatcher.groups(for: forwardInputs, stocks: forwardStocks)
        let backward = OptionStrategyMatcher.groups(for: forwardInputs.reversed(), stocks: forwardStocks.reversed())

        XCTAssertEqual(forward, backward)
        XCTAssertEqual(forward.map(\.kind), [.butterfly])
        XCTAssertEqual(forward[0].legs.count, 3)
        XCTAssertEqual(Set(forward[0].legs.map(\.id)).count, 3)
        XCTAssertEqual(forward[0].legs[1].input.averageCost, 6)
    }

    func testOCCSymbolStripsSpacesRejectsInvalidDatesAndExtractsBaseUnderlying() throws {
        let padded = try XCTUnwrap(OCCOptionSymbol("AAPL  270115C00200000"))
        XCTAssertEqual(padded.symbol, "AAPL270115C00200000")
        XCTAssertEqual(padded.underlying, "AAPL")
        XCTAssertEqual(OCCOptionSymbol.underlyingSymbol(for: "AAPL  270115C00200000", isOption: true), "AAPL")
        XCTAssertEqual(OCCOptionSymbol.baseUnderlying(from: "AAPL1"), "AAPL")
        XCTAssertEqual(OCCOptionSymbol.baseUnderlying(from: "BRK.B"), "BRK.B")

        XCTAssertNil(OCCOptionSymbol("AAPL270231C00200000"))
        XCTAssertNil(OCCOptionSymbol("AAPL270115C00000000"))
    }

    func testGuaranteedProfitCollarBoundTextAndScrubDenominator() throws {
        let collar = try XCTUnwrap(OptionStrategyMatcher.groups(
            for: [
                leg(.put, 140, qty: 1, cost: 2),
                leg(.call, 160, qty: -1, cost: 2)
            ],
            stocks: [shares(100, cost: 100)]
        ).first)

        let spec = try XCTUnwrap(OptionStrategyDisplay.payoffSpec(collar, underlyingPrice: 150))
        let metrics = OptionPayoffEngine.computeMetrics(for: spec)
        assertBound(metrics.maxProfit, 6000)
        assertBound(metrics.maxLoss, 4000)
        XCTAssertTrue(metrics.breakevens.isEmpty)

        let en = Locale(identifier: "en")
        XCTAssertEqual(OptionStrategyDisplay.boundText(metrics.maxLossDecimal, locale: en), "+$4,000.00")
        XCTAssertEqual(OptionStrategyDisplay.boundText(metrics.maxProfitDecimal, locale: en), "+$6,000.00")

        // Scrubbing at 150 gives +$5,000 over $10,000 deployed capital -> +50% (not 5000 / 4000 = 125%).
        let span = metrics.priceMax - metrics.priceMin
        let normX = CGFloat((150 - metrics.priceMin) / span)
        let sample = OptionPayoffEngine.scrubSample(spec: spec, metrics: metrics, normalizedX: normX)
        XCTAssertEqual(sample.expirationPnL, 5000, accuracy: 1)
        XCTAssertEqual(sample.returnFraction ?? 0, 0.5, accuracy: 0.01)
    }

    func testPayoffEngineBreakevenEdgeCasesAndExactDecimalPrecision() {
        // 1. Butterfly touching 0 at body strike: 190/200/210 bought for 10.
        let touchZero = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(right: .call, side: .long, strike: Decimal(190), premium: Decimal(12)),
                OptionPayoffLeg(right: .call, side: .short, strike: Decimal(200), premium: Decimal(2), ratio: 2),
                OptionPayoffLeg(right: .call, side: .long, strike: Decimal(210), premium: Decimal(2))
            ],
            contracts: 1
        )
        let touchMetrics = OptionPayoffEngine.computeMetrics(for: touchZero)
        XCTAssertEqual(touchMetrics.breakevensDecimal, [200])

        // 2. Zero-cost bull call spread: flat 0 for [0, 140], breakeven is 140.
        let zeroCostSpread = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(right: .call, side: .long, strike: Decimal(140), premium: Decimal(5)),
                OptionPayoffLeg(right: .call, side: .short, strike: Decimal(150), premium: Decimal(5))
            ],
            contracts: 1000
        )
        let zeroSpreadMetrics = OptionPayoffEngine.computeMetrics(for: zeroCostSpread)
        XCTAssertEqual(zeroSpreadMetrics.breakevensDecimal, [140])

        // 3. Large SPX 5000 zero-cost spread: exact Decimal math produces zero false breakevens.
        let largeZeroSpread = OptionPayoffSpec(
            legs: [
                OptionPayoffLeg(right: .call, side: .long, strike: Decimal(5000), premium: Decimal(string: "12.34")!),
                OptionPayoffLeg(right: .call, side: .short, strike: Decimal(5050), premium: Decimal(string: "12.34")!)
            ],
            contracts: 1000
        )
        XCTAssertEqual(OptionPayoffEngine.computeMetrics(for: largeZeroSpread).breakevensDecimal, [5000])

        // 4. Stock-only price domain does not collapse to (0, 1).
        let stockOnly = OptionPayoffSpec(
            legs: [],
            stock: OptionPayoffStock(costBasis: Decimal(100), ratio: Decimal(1)),
            contracts: 1
        )
        let stockMetrics = OptionPayoffEngine.computeMetrics(for: stockOnly)
        XCTAssertEqual(stockMetrics.breakevensDecimal, [100])
        XCTAssertGreaterThan(stockMetrics.priceMax, 110)

        // 5. Fractional contract quantity must be rejected by payoffSpec instead of truncating.
        let fractionalGroup = OptionStrategyMatcher.groups(for: [
            leg(.call, 200, qty: Decimal(string: "1.5")!, cost: 3)
        ]).first!
        XCTAssertNil(OptionStrategyDisplay.payoffSpec(fractionalGroup, underlyingPrice: 205))
    }

    func testLongExpirationRespectsAppLocaleAndUTCTimeZone() {
        let en = OptionStrategyDisplay.longExpiration(20270115, locale: Locale(identifier: "en_US"))
        let zh = OptionStrategyDisplay.longExpiration(20270115, locale: Locale(identifier: "zh-Hans"))

        XCTAssertTrue(en.contains("Jan") && en.contains("15") && en.contains("2027"), "Got \(en)")
        XCTAssertTrue(zh.contains("2027") && zh.contains("1") && zh.contains("15"), "Got \(zh)")
        XCTAssertNotEqual(en, zh)
    }

    func testLegInputPreservesNegativeDilutedCostAndHandlesUnsignedShort() throws {
        let negativeCostShort = Holding(
            assetID: nil, symbol: "AAPL270115C00200000", exchange: nil, assetClass: "us_option",
            assetMarginable: nil, quantity: "-2", quantityAvailable: "-2",
            averageEntryPrice: "-1.50", side: nil, marketValue: nil, costBasis: nil,
            unrealizedPL: nil, unrealizedPLPC: nil, unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil, currentPrice: "2.00", lastDayPrice: nil, changeToday: nil
        )
        let leg = try XCTUnwrap(OptionStrategyLegInput(position: negativeCostShort))
        XCTAssertEqual(leg.quantity, -2)
        XCTAssertEqual(leg.averageCost, Decimal(string: "-1.50"))
        XCTAssertEqual(leg.price, 2)
    }

    func testStrategyLookupAndPortfolioStateCacheTrackLiveUpdatesAndClose() throws {
        func option(_ symbol: String, qty: String, price: String) -> Holding {
            Holding(
                assetID: nil, symbol: symbol, exchange: nil, assetClass: "us_option", assetMarginable: nil,
                quantity: qty, quantityAvailable: qty, averageEntryPrice: "1.00", side: qty.hasPrefix("-") ? "short" : "long",
                marketValue: nil, costBasis: nil, unrealizedPL: nil, unrealizedPLPC: nil,
                unrealizedIntradayPL: nil, unrealizedIntradayPLPC: nil, currentPrice: price,
                lastDayPrice: nil, changeToday: nil
            )
        }

        var state = PortfolioState()
        state.applyPositions([
            option("NVDA270219C00140000", qty: "1", price: "2.00"),
            option("NVDA270219C00150000", qty: "-1", price: "1.00")
        ])

        let spread = try XCTUnwrap(state.optionStrategies.first { $0.kind == .bullCallSpread })
        XCTAssertEqual(state.optionStrategy(id: spread.id)?.unrealizedProfitLoss, 100)

        // Price update keeps same ID and updates P&L.
        state.applyPositions([
            option("NVDA270219C00140000", qty: "1", price: "3.00"),
            option("NVDA270219C00150000", qty: "-1", price: "1.00")
        ])
        XCTAssertEqual(state.optionStrategy(id: spread.id)?.unrealizedProfitLoss, 200)

        // Closing one leg drops the spread from cache.
        state.applyPositions([
            option("NVDA270219C00140000", qty: "1", price: "3.00")
        ])
        XCTAssertNil(state.optionStrategy(id: spread.id))
    }

    // MARK: - Share posters

    func testPositionsSharePayloadSortsAllocationByValueAndKeepsLeftoverSingleLegPositive() throws {
        func makeHolding(
            symbol: String,
            assetClass: String,
            qty: String,
            side: String,
            avgEntry: String,
            price: String,
            marketValue: String,
            unrealizedPL: String,
            currency: String? = "USD"
        ) -> Holding {
            Holding(
                assetID: symbol,
                symbol: symbol,
                exchange: nil,
                assetClass: assetClass,
                assetMarginable: nil,
                quantity: qty,
                quantityAvailable: qty,
                averageEntryPrice: avgEntry,
                side: side,
                marketValue: marketValue,
                costBasis: nil,
                unrealizedPL: unrealizedPL,
                unrealizedPLPC: nil,
                unrealizedIntradayPL: nil,
                unrealizedIntradayPLPC: nil,
                currentPrice: price,
                lastDayPrice: nil,
                changeToday: nil,
                currency: currency
            )
        }

        let account = try JSONDecoder().decode(
            AlpacaAccount.self,
            from: Data(#"{"id":"acct-1","currency":"usd"}"#.utf8)
        )

        // Large low-P&L stock + 4 smaller high-P&L positions + 1 HKD holding.
        let positions: [Holding] = [
            makeHolding(
                symbol: "BOXX", assetClass: "us_equity", qty: "1000", side: "long",
                avgEntry: "100.00", price: "100.05", marketValue: "100050", unrealizedPL: "50", currency: nil
            ),
            makeHolding(
                symbol: "AAPL", assetClass: "us_equity", qty: "5", side: "long",
                avgEntry: "180.00", price: "220.00", marketValue: "1100", unrealizedPL: "200"
            ),
            makeHolding(
                symbol: "MSFT", assetClass: "us_equity", qty: "2", side: "long",
                avgEntry: "400.00", price: "550.00", marketValue: "1100", unrealizedPL: "300"
            ),
            // Bull put spread (2 units) + leftover 1 short put on NVDA
            makeHolding(
                symbol: "NVDA270115P00120000", assetClass: "us_option", qty: "2", side: "long",
                avgEntry: "2.00", price: "1.00", marketValue: "200", unrealizedPL: "-200"
            ),
            makeHolding(
                symbol: "NVDA270115P00130000", assetClass: "us_option", qty: "-3", side: "short",
                avgEntry: "5.00", price: "3.00", marketValue: "-900", unrealizedPL: "600"
            ),
            // Single contract for singular unit text check
            makeHolding(
                symbol: "TSLA270115C00300000", assetClass: "us_option", qty: "1", side: "long",
                avgEntry: "10.00", price: "14.00", marketValue: "1400", unrealizedPL: "400"
            ),
            // Foreign currency should be excluded from USD allocation & countedHoldings
            makeHolding(
                symbol: "0700.HK", assetClass: "us_equity", qty: "100", side: "long",
                avgEntry: "300.00", price: "350.00", marketValue: "35000", unrealizedPL: "5000", currency: "HKD"
            )
        ]

        let payload = PositionsSharePayload(positions: positions, account: account)
        let en = Locale(identifier: "en")

        // Case-insensitive currency match excludes 0700.HK (6 USD items: BOXX, AAPL, MSFT, NVDA spread, NVDA leftover put, TSLA call).
        XCTAssertEqual(payload.countedHoldings.count, 6)

        // Allocation slices must be ordered by market value descending, so BOXX is first instead of "Others".
        let slices = payload.allocationSlices(limit: 4, locale: en)
        XCTAssertEqual(slices.count, 4)
        XCTAssertEqual(slices.first?.title, "BOXX")
        XCTAssertEqual(slices.last?.id, "others")

        // Visible rows are ordered by |unrealizedPL| descending (HKD 0700.HK is top, then NVDA leftover/spread/TSLA).
        let rows = payload.visibleRows(limit: 5)
        XCTAssertEqual(rows.count, 5)

        // Multi-leg credit spread quotes net credit as negative per share; leftover short single leg stays positive.
        let spread = try XCTUnwrap(payload.holdings.first { $0.title(locale: en) == "NVDA Bull put spread" })
        XCTAssertEqual(spread.entryPriceText, "-$3.00")
        XCTAssertEqual(spread.latestPriceText, "-$2.00")

        let leftoverShort = try XCTUnwrap(payload.holdings.first { $0.title(locale: en) == "NVDA Put 130" })
        XCTAssertEqual(leftoverShort.entryPriceText, "$5.00")
        XCTAssertEqual(leftoverShort.latestPriceText, "$3.00")
        XCTAssertEqual(leftoverShort.subtitle(locale: en), "1/15 · -1 contract")

        let singleContract = try XCTUnwrap(payload.holdings.first { $0.title(locale: en) == "TSLA Call 300" })
        XCTAssertEqual(singleContract.subtitle(locale: en), "1/15 · +1 contract")
    }

    @MainActor
    func testSharePostersRenderAcrossLocalesColorSchemesAndEdgeStrategies() throws {
        let single = OptionStrategyMatcher.groups(for: [
            leg(.call, 340, on: "MSFT", exp: 20270115, qty: 1, cost: Decimal(string: "5.25")!, price: Decimal(string: "7.80")!)
        ]).first!

        let ironButterfly = OptionStrategyMatcher.groups(for: [
            leg(.put, 190, on: "AAPL", exp: 20270115, qty: 2, cost: 1, price: Decimal(string: "0.80")!),
            leg(.put, 200, on: "AAPL", exp: 20270115, qty: -2, cost: 4, price: Decimal(string: "3.20")!),
            leg(.call, 200, on: "AAPL", exp: 20270115, qty: -2, cost: 4, price: Decimal(string: "3.30")!),
            leg(.call, 210, on: "AAPL", exp: 20270115, qty: 2, cost: 1, price: Decimal(string: "0.90")!)
        ]).first!

        // Calendar spread with near/far ratio that previously overlapped labels (21d/30d).
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        func yyyymmdd(daysFromToday: Int) -> Int {
            let d = cal.date(byAdding: .day, value: daysFromToday, to: today)!
            let c = cal.dateComponents([.year, .month, .day], from: d)
            return c.year! * 10_000 + c.month! * 100 + c.day!
        }
        let calendarSpread = OptionStrategyMatcher.groups(for: [
            leg(.call, 200, on: "NVDA", exp: yyyymmdd(daysFromToday: 21), qty: -10, cost: Decimal(string: "4.125")!, price: Decimal(string: "3.800")!),
            leg(.call, 200, on: "NVDA", exp: yyyymmdd(daysFromToday: 30), qty: 10, cost: Decimal(string: "5.250")!, price: Decimal(string: "5.100")!)
        ]).first!

        let coveredCallMissingCost = OptionStrategyMatcher.groups(
            for: [leg(.call, 220, on: "AAPL", exp: 20270115, qty: -1, cost: nil, price: 2)],
            stocks: [OptionStrategyStockInput(underlying: "AAPL", quantity: 100, averageCost: 190, price: 210)]
        ).first!

        for group in [single, ironButterfly, calendarSpread, coveredCallMissingCost] {
            let payload = OptionStrategySharePayload(group: group, underlyingPrice: 200)
            for localeID in ["en", "zh-Hans"] {
                for scheme in [ColorScheme.light, ColorScheme.dark] {
                    XCTAssertNotNil(
                        OptionStrategyShareSheet.makeRenderedImage(
                            payload: payload,
                            locale: Locale(identifier: localeID),
                            colorScheme: scheme
                        )
                    )
                }
            }
        }

        // Render PositionsShareSheet with 5 option/strategy rows in zh-Hans & en.
        func optHolding(_ symbol: String, qty: String, side: String, mv: String, pl: String) -> Holding {
            Holding(
                assetID: symbol, symbol: symbol, exchange: nil, assetClass: "us_option",
                assetMarginable: nil, quantity: qty, quantityAvailable: qty,
                averageEntryPrice: "3.00", side: side, marketValue: mv, costBasis: nil,
                unrealizedPL: pl, unrealizedPLPC: nil, unrealizedIntradayPL: nil,
                unrealizedIntradayPLPC: nil, currentPrice: "4.00", lastDayPrice: nil, changeToday: nil
            )
        }
        let portfolioPayload = PositionsSharePayload(
            positions: [
                optHolding("AAPL270115C00200000", qty: "2", side: "long", mv: "800", pl: "200"),
                optHolding("AAPL270115C00210000", qty: "-2", side: "short", mv: "-400", pl: "150"),
                optHolding("MSFT270115P00470000", qty: "1", side: "long", mv: "400", pl: "100"),
                optHolding("NVDA270115C00140000", qty: "3", side: "long", mv: "1200", pl: "300"),
                optHolding("GOOGL270115C00200000", qty: "-1", side: "short", mv: "-400", pl: "-80"),
                optHolding("AMZN270115P00200000", qty: "2", side: "long", mv: "800", pl: "120")
            ],
            account: nil
        )
        for localeID in ["en", "zh-Hans"] {
            XCTAssertNotNil(
                PositionsShareSheet.makeRenderedImage(
                    payload: portfolioPayload,
                    locale: Locale(identifier: localeID),
                    colorScheme: .dark
                )
            )
        }
    }
}
