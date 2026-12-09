import XCTest
@testable import vicu

final class AssetPositionSharePerformanceTests: XCTestCase {
    func testSharePerformanceUsesUnrealizedProfitLoss() {
        let position = makePosition(
            unrealizedPL: "120.00",
            unrealizedPLPC: "0.25",
            unrealizedIntradayPL: "5.00",
            unrealizedIntradayPLPC: "0.01"
        )

        let performance = AssetPositionSharePerformance.unrealized(position: position)

        XCTAssertEqual(performance.amount ?? .nan, 120.0, accuracy: 0.0001)
        XCTAssertEqual(performance.percent ?? .nan, 0.25, accuracy: 0.0001)
    }

    func testSharePerformanceFallsBackToMarketValueAndCostBasis() {
        let position = makePosition(
            marketValue: "1250.00",
            costBasis: "1000.00",
            unrealizedPL: nil,
            unrealizedPLPC: nil
        )

        let performance = AssetPositionSharePerformance.unrealized(position: position)

        XCTAssertEqual(performance.amount ?? .nan, 250.0, accuracy: 0.0001)
        XCTAssertEqual(performance.percent ?? .nan, 0.25, accuracy: 0.0001)
    }

    func testDefaultScopeUsesPositionWhenIntradayIsZero() {
        let position = makePosition(
            unrealizedPL: "240.00",
            unrealizedPLPC: "0.24",
            unrealizedIntradayPL: "0.00",
            unrealizedIntradayPLPC: "0.00"
        )

        XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .position)
    }

    func testDefaultScopeUsesIntradayWhenIntradayHasMovement() {
        let position = makePosition(
            unrealizedPL: "240.00",
            unrealizedPLPC: "0.24",
            unrealizedIntradayPL: "12.50",
            unrealizedIntradayPLPC: "0.012"
        )

        XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .intraday)
    }

    func testDefaultScopeUsesIntradayWhenOnlyPercentMoves() {
        let position = makePosition(
            unrealizedPL: "240.00",
            unrealizedPLPC: "0.24",
            unrealizedIntradayPL: "0.00",
            unrealizedIntradayPLPC: "0.0005"
        )

        XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .intraday)
    }

    func testDefaultScopeFallsBackToIntradayWhenNoPerformanceIsAvailable() {
        let position = makePosition(
            marketValue: nil,
            costBasis: nil,
            currentPrice: nil,
            lastDayPrice: nil,
            changeToday: nil
        )

        XCTAssertEqual(AssetPositionShareScope.defaultScope(for: position), .intraday)
    }

    func testShortPositionFallbackPercentPreservesProfitLossSign() {
        let profitableShort = makePosition(
            quantity: "-10",
            side: "short",
            marketValue: "-800.00",
            costBasis: "-1000.00",
            unrealizedPL: nil,
            unrealizedPLPC: nil
        )
        let gain = AssetPositionSharePerformance.unrealized(position: profitableShort)
        XCTAssertEqual(gain.amount ?? .nan, 200.0, accuracy: 0.0001)
        XCTAssertEqual(gain.percent ?? .nan, 0.20, accuracy: 0.0001)

        let losingShort = makePosition(
            quantity: "-10",
            side: "short",
            marketValue: "-1250.00",
            costBasis: "-1000.00",
            unrealizedPL: nil,
            unrealizedPLPC: nil
        )
        let loss = AssetPositionSharePerformance.unrealized(position: losingShort)
        XCTAssertEqual(loss.amount ?? .nan, -250.0, accuracy: 0.0001)
        XCTAssertEqual(loss.percent ?? .nan, -0.25, accuracy: 0.0001)
    }

    private func makePosition(
        symbol: String = "AAPL",
        exchange: String? = "NASDAQ",
        assetClass: String? = "us_equity",
        quantity: String? = "10",
        averageEntryPrice: String? = "100.00",
        side: String? = "long",
        marketValue: String? = "1120.00",
        costBasis: String? = "1000.00",
        unrealizedPL: String? = nil,
        unrealizedPLPC: String? = nil,
        unrealizedIntradayPL: String? = nil,
        unrealizedIntradayPLPC: String? = nil,
        currentPrice: String? = "112.00",
        lastDayPrice: String? = "111.50",
        changeToday: String? = "0.0045"
    ) -> Holding {
        Holding(
            assetID: nil,
            symbol: symbol,
            exchange: exchange,
            assetClass: assetClass,
            assetMarginable: true,
            quantity: quantity,
            quantityAvailable: quantity,
            averageEntryPrice: averageEntryPrice,
            side: side,
            marketValue: marketValue,
            costBasis: costBasis,
            unrealizedPL: unrealizedPL,
            unrealizedPLPC: unrealizedPLPC,
            unrealizedIntradayPL: unrealizedIntradayPL,
            unrealizedIntradayPLPC: unrealizedIntradayPLPC,
            currentPrice: currentPrice,
            lastDayPrice: lastDayPrice,
            changeToday: changeToday
        )
    }
}
