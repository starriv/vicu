import CoreGraphics
import XCTest
@testable import vicu

final class HomeHoldingsSegmentsTests: XCTestCase {
    private func position(_ symbol: String, marketValue: String, unrealizedPL: String? = "0") -> AlpacaPosition {
        AlpacaPosition(
            assetID: nil,
            symbol: symbol,
            exchange: "NASDAQ",
            assetClass: "us_equity",
            assetMarginable: true,
            quantity: "1",
            quantityAvailable: "1",
            averageEntryPrice: nil,
            side: "long",
            marketValue: marketValue,
            costBasis: nil,
            unrealizedPL: unrealizedPL,
            unrealizedPLPC: nil,
            unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil,
            currentPrice: nil,
            lastDayPrice: nil,
            changeToday: nil
        )
    }

    private func titles(_ segments: [HomeHoldingsSegment]) -> [String] {
        segments.map { segment in
            switch segment.kind {
            case .position(let position): position.symbol
            case .category(let category): category.rawValue
            case .others(let count): "others-\(count)"
            case .cash: "cash"
            }
        }
    }

    func testHoldingsAreSortedByValueWithCashLastAndWeightsSumToOne() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("AAPL", marketValue: "1500"),
                position("NVDA", marketValue: "2500", unrealizedPL: "120.5"),
                position("TSLA", marketValue: "-1000", unrealizedPL: "-40")
            ],
            cashBalance: 5000
        )

        XCTAssertEqual(titles(segments), ["NVDA", "AAPL", "TSLA", "cash"])
        XCTAssertEqual(segments.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9)
        XCTAssertEqual(segments[0].weight, 0.25, accuracy: 1e-9)
        XCTAssertEqual(segments[2].value, 1000, accuracy: 1e-9)
        XCTAssertEqual(segments[0].unrealizedPL ?? 0, 120.5, accuracy: 1e-9)
        XCTAssertNil(segments[3].unrealizedPL)
    }

    func testSmallestHoldingsMergeIntoOthersBeyondTheLimit() {
        let positions = (1...9).map { position("S\($0)", marketValue: "\($0 * 100)", unrealizedPL: "\($0)") }

        let segments = HomeHoldingsSegments.byHolding(positions: positions, cashBalance: 0)

        XCTAssertEqual(titles(segments), ["S9", "S8", "S7", "S6", "S5", "S4", "others-3"])
        XCTAssertEqual(segments.last?.value ?? 0, 600, accuracy: 1e-9)
        XCTAssertEqual(segments.last?.unrealizedPL ?? 0, 6, accuracy: 1e-9)
        XCTAssertEqual(segments.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9)
    }

    func testSevenHoldingsStayIndividual() {
        let positions = (1...7).map { position("S\($0)", marketValue: "\($0 * 100)") }

        let segments = HomeHoldingsSegments.byHolding(positions: positions, cashBalance: 0)

        XCTAssertEqual(segments.count, 7)
        XCTAssertFalse(titles(segments).contains { $0.hasPrefix("others") })
    }

    func testNegativeCashAndEmptyPositionsProduceNoCashSegment() {
        XCTAssertTrue(HomeHoldingsSegments.byHolding(positions: [], cashBalance: -200).isEmpty)

        let segments = HomeHoldingsSegments.byHolding(
            positions: [position("NVDA", marketValue: "1000")],
            cashBalance: -200
        )
        XCTAssertEqual(titles(segments), ["NVDA"])
        XCTAssertEqual(segments[0].weight, 1, accuracy: 1e-9)
    }

    func testCategorySegmentsRenormaliseAndMapCash() {
        let allocation = PortfolioAllocationBreakdown(
            segments: [
                PortfolioAllocationSegment(category: .stock, value: 600, weight: 0.3, count: 2, unrealizedPL: 50),
                PortfolioAllocationSegment(category: .etf, value: 0, weight: 0, count: 0, unrealizedPL: 0),
                PortfolioAllocationSegment(category: .cash, value: 200, weight: 0.1, count: 0, unrealizedPL: 0)
            ],
            totalGrossValue: 800,
            netEquity: 800,
            cashBalance: 200,
            buyingPower: 200,
            longMarketValue: 600,
            shortMarketValue: 0,
            leverageRatio: 1,
            currencyCode: "USD"
        )

        let segments = HomeHoldingsSegments.byCategory(allocation: allocation)

        XCTAssertEqual(titles(segments), ["stock", "cash"])
        XCTAssertEqual(segments[0].weight, 0.75, accuracy: 1e-9)
        XCTAssertEqual(segments[0].unrealizedPL ?? 0, 50, accuracy: 1e-9)
        XCTAssertNil(segments[1].unrealizedPL)
    }

    func testTapFractionRunsClockwiseFromTwelveOClock() throws {
        let size = CGSize(width: 200, height: 200)

        XCTAssertEqual(try XCTUnwrap(HomeHoldingsSegments.fraction(at: CGPoint(x: 100, y: 10), in: size)), 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(HomeHoldingsSegments.fraction(at: CGPoint(x: 190, y: 100), in: size)), 0.25, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(HomeHoldingsSegments.fraction(at: CGPoint(x: 100, y: 190), in: size)), 0.5, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(HomeHoldingsSegments.fraction(at: CGPoint(x: 10, y: 100), in: size)), 0.75, accuracy: 1e-6)
    }

    func testTapsInTheHoleOrOutsideTheRingAreIgnored() {
        let size = CGSize(width: 200, height: 200)

        XCTAssertNil(HomeHoldingsSegments.fraction(at: CGPoint(x: 100, y: 100), in: size))
        XCTAssertNil(HomeHoldingsSegments.fraction(at: CGPoint(x: 120, y: 110), in: size))
        XCTAssertNil(HomeHoldingsSegments.fraction(at: CGPoint(x: 0, y: 0), in: size))
    }

    func testFractionMapsToTheSegmentItFallsIn() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [position("NVDA", marketValue: "500"), position("AAPL", marketValue: "300")],
            cashBalance: 200
        )

        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0, in: segments), 0)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.49, in: segments), 0)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.5, in: segments), 1)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.95, in: segments), 2)
        XCTAssertNil(HomeHoldingsSegments.index(atFraction: 1, in: segments))
        XCTAssertNil(HomeHoldingsSegments.index(atFraction: 0.2, in: []))
    }

    func testOthersSegmentReturnsNilUnrealizedPLWhenAllRemainderPLsAreNil() {
        let positions = (1...8).map {
            position("S\($0)", marketValue: "\($0 * 100)", unrealizedPL: $0 <= 2 ? nil : "\($0)")
        }

        let segments = HomeHoldingsSegments.byHolding(positions: positions, cashBalance: 0)
        let others = segments.last { if case .others = $0.kind { return true }; return false }
        XCTAssertNil(others?.unrealizedPL)
    }

    func testDecimalSummationPreservesPrecisionWithoutFloatingDrift() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [
                position("A", marketValue: "0.1", unrealizedPL: "0.1"),
                position("B", marketValue: "0.2", unrealizedPL: "0.2"),
                position("C", marketValue: "100", unrealizedPL: "1"),
                position("D", marketValue: "100", unrealizedPL: "1"),
                position("E", marketValue: "100", unrealizedPL: "1"),
                position("F", marketValue: "100", unrealizedPL: "1"),
                position("G", marketValue: "100", unrealizedPL: "1"),
                position("H", marketValue: "100", unrealizedPL: "1")
            ],
            cashBalance: 0
        )

        let others = segments.last { if case .others = $0.kind { return true }; return false }
        XCTAssertEqual(others?.value ?? 0, 0.3, accuracy: 1e-12)
        XCTAssertEqual(others?.unrealizedPL ?? 0, 0.3, accuracy: 1e-12)
    }

    @MainActor
    func testBrandSymbolForOptionsAndStocks() {
        XCTAssertEqual(
            HomeHoldingsRingCard.brandSymbol(for: position("NVDA260619C00150000", marketValue: "100")),
            "NVDA"
        )
        XCTAssertEqual(
            HomeHoldingsRingCard.brandSymbol(for: position("AAPL  260619C00200000", marketValue: "100")),
            "AAPL"
        )
        XCTAssertEqual(
            HomeHoldingsRingCard.brandSymbol(for: position("AAPL1260619C00150000", marketValue: "100")),
            "AAPL"
        )

        let nonOCCOption = AlpacaPosition(
            assetID: nil,
            symbol: "CUSTOM_OPTION_SYMBOL",
            exchange: nil,
            assetClass: "us_option",
            assetMarginable: false,
            quantity: "1",
            quantityAvailable: "1",
            averageEntryPrice: nil,
            side: "long",
            marketValue: "100",
            costBasis: nil,
            unrealizedPL: nil,
            unrealizedPLPC: nil,
            unrealizedIntradayPL: nil,
            unrealizedIntradayPLPC: nil,
            currentPrice: nil,
            lastDayPrice: nil,
            changeToday: nil
        )
        XCTAssertEqual(HomeHoldingsRingCard.brandSymbol(for: nonOCCOption), "CUSTOM_OPTION_SYMBOL")
        XCTAssertEqual(HomeHoldingsRingCard.brandSymbol(for: position(" msft ", marketValue: "100")), "MSFT")
    }

    func testDisplayWeightsLeaveVisibleSegmentsUntouched() {
        let weights = HomeHoldingsSegments.displayWeights(for: [0.5, 0.3, 0.2])

        XCTAssertEqual(weights[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(weights[1], 0.3, accuracy: 1e-9)
        XCTAssertEqual(weights[2], 0.2, accuracy: 1e-9)
    }

    func testDisplayWeightsLiftSmallSegmentsAndKeepProportionsOfTheRest() {
        let weights = HomeHoldingsSegments.displayWeights(for: [0.6, 0.39, 0.006, 0.004], minimum: 0.025)

        XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertEqual(weights[2], 0.025, accuracy: 1e-9)
        XCTAssertEqual(weights[3], 0.025, accuracy: 1e-9)
        XCTAssertEqual(weights[0] / weights[1], 0.6 / 0.39, accuracy: 1e-9)
        XCTAssertEqual(weights[0] + weights[1], 0.95, accuracy: 1e-9)
    }

    func testDisplayWeightsLiftSegmentsPushedBelowTheMinimumByTheRescale() {
        // 0.0255 is above the minimum on its own but falls under it once the larger segments give up sweep.
        let weights = HomeHoldingsSegments.displayWeights(for: [0.9, 0.0545, 0.0255, 0.01, 0.01], minimum: 0.025)

        XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertTrue(weights.allSatisfy { $0 >= 0.025 - 1e-9 })
        XCTAssertEqual(weights[2], 0.025, accuracy: 1e-9)
        XCTAssertEqual(weights[0], 0.9 * 0.925 / 0.9545, accuracy: 1e-9)
        XCTAssertEqual(weights[0] / weights[1], 0.9 / 0.0545, accuracy: 1e-9)
    }

    func testDisplayWeightsFallBackToEqualSharesWhenTheMinimumCannotFit() {
        let weights = HomeHoldingsSegments.displayWeights(for: [0.97, 0.01, 0.01, 0.01], minimum: 0.4)

        XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertTrue(weights.allSatisfy { abs($0 - 0.25) < 1e-9 })
        XCTAssertTrue(HomeHoldingsSegments.displayWeights(for: []).isEmpty)
        XCTAssertEqual(HomeHoldingsSegments.displayWeights(for: [3]), [1])
    }

    func testTinyHoldingKeepsItsTrueWeightButGetsAVisibleSweepAndTapTarget() {
        let segments = HomeHoldingsSegments.byHolding(
            positions: [position("NVDA", marketValue: "9950"), position("KO", marketValue: "50")],
            cashBalance: 0
        )

        XCTAssertEqual(segments[1].weight, 0.005, accuracy: 1e-9)
        XCTAssertEqual(segments[1].displayWeight, 0.025, accuracy: 1e-9)
        XCTAssertEqual(segments[0].displayWeight, 0.975, accuracy: 1e-9)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.98, in: segments), 1)
        XCTAssertEqual(HomeHoldingsSegments.index(atFraction: 0.97, in: segments), 0)
    }
}
