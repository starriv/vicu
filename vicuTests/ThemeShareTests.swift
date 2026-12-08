import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import vicu

struct ThemeShareTests {
    private static let heatmapSize = CGSize(width: 528, height: 206)
    private static let noBriefHeatmapSize = CGSize(width: 528, height: 375)

    private func member(_ symbol: String, _ changePercent: Double?) -> ThemeMember {
        ThemeMember(
            symbol: symbol,
            name: symbol,
            exchange: "NASDAQ",
            fractionable: true,
            note: "",
            checkedAt: nil,
            quote: changePercent.map {
                ThemeMemberQuote(
                    price: 100,
                    previousClose: 100,
                    changePercent: $0,
                    sessionDateISO: "2026-12-07",
                    priceAsOf: nil
                )
            }
        )
    }

    private func brief(
        sessionDateISO: String?,
        driverEn: String = "Mega caps edge higher",
        driverZh: String = "超大市值股小幅收高"
    ) -> CloudThemeBrief {
        CloudThemeBrief(
            slug: "mega-cap",
            sessionDateISO: sessionDateISO,
            driverEn: driverEn,
            driverZh: driverZh,
            breadthEn: "Ten of twelve members rose.",
            breadthZh: "12 只成分股中 10 只上涨。",
            riskEn: "",
            riskZh: "",
            generatedAt: nil,
            slot: .postMarket
        )
    }

    private func quoteSummary(
        changePercent: Double = 1.5,
        advancers: Int = 8,
        decliners: Int = 2,
        unchanged: Int = 0,
        sessionDateISO: String? = "2026-12-07"
    ) -> ThemeQuoteSummary {
        ThemeQuoteSummary(
            changePercent: changePercent,
            advancers: advancers,
            decliners: decliners,
            unchanged: unchanged,
            quotedCount: advancers + decliners + unchanged,
            memberCount: advancers + decliners + unchanged,
            sessionDateISO: sessionDateISO,
            priceAsOf: nil,
            updatedAt: nil
        )
    }

    private func theme(
        name: String = "Mega Cap",
        nameZh: String = "超大市值",
        quote: ThemeQuoteSummary? = nil,
        heat: ThemeHeat? = ThemeHeat(score: 88, rank: 1, sessionDateISO: "2026-12-07", change5DPercent: 3.4, change20DPercent: 8.2)
    ) -> InvestmentTheme {
        InvestmentTheme(
            id: "mega-cap",
            slug: "mega-cap",
            name: name,
            nameZh: nameZh,
            memberCount: 10,
            quote: quote ?? quoteSummary(),
            heat: heat
        )
    }

    // MARK: - Squarified layout

    @Test
    func squarifiedRectsTileTheBoundsWithProportionalAreas() {
        let weights: [Double] = [1.71, 1.12, 0.94, 0.63, 0.62, 0.58, 0.47, 0.43, 0.43, 0.43, 0.43, 0.43]
        let size = Self.heatmapSize
        let rects = SquarifiedTreemapLayout.rects(weights: weights, in: size)
        let total = weights.reduce(0, +)
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -0.001, dy: -0.001)

        #expect(rects.count == weights.count)
        for (weight, rect) in zip(weights, rects) {
            #expect(bounds.contains(rect))
            let expectedArea = weight / total * size.width * size.height
            #expect(abs(rect.width * rect.height - expectedArea) < 0.01)
        }

        for first in rects.indices {
            for second in rects.indices where second > first {
                let overlap = rects[first].intersection(rects[second])
                #expect(overlap.isNull || overlap.width * overlap.height < 0.001)
            }
        }
    }

    @Test
    func squarifiedKeepsEveryCellReadableAcrossCompact18AndNoBrief24Layouts() {
        let compactLinear = (0..<17).map { Double(30 - $0) } + [7.5]
        let compactBigAndFlat = [1.0] + Array(repeating: 0.25, count: 17)
        let compactEqual = Array(repeating: 1.0, count: 18)

        for weights in [compactLinear, compactBigAndFlat, compactEqual] {
            let rects = SquarifiedTreemapLayout.rects(weights: weights, in: Self.heatmapSize)
            #expect(rects.count == 18)
            #expect(rects.allSatisfy { $0.width >= 45 && $0.height >= 38 })
            #expect(rects[0].minX == 0 && rects[0].minY == 0)
        }

        let noBriefWeights = (0..<23).map { max(Double(30 - $0), 7.5) } + [7.5]
        let noBriefRects = SquarifiedTreemapLayout.rects(weights: noBriefWeights, in: Self.noBriefHeatmapSize)
        #expect(noBriefRects.count == 24)
        #expect(noBriefRects.allSatisfy { $0.width >= 40 && $0.height >= 38 })
    }

    @Test
    func squarifiedHandlesInvalidInputsAndSingleElement() {
        let single = SquarifiedTreemapLayout.rects(weights: [3.5], in: Self.heatmapSize)
        #expect(single == [CGRect(origin: .zero, size: Self.heatmapSize)])

        let rects = SquarifiedTreemapLayout.rects(
            weights: [2, 0, -1, .nan, .infinity, -.infinity, 1],
            in: CGSize(width: 300, height: 100)
        )
        #expect(rects[1] == .zero && rects[2] == .zero && rects[3] == .zero && rects[4] == .zero && rects[5] == .zero)
        #expect(abs(rects[0].width * rects[0].height - 20_000) < 0.01)
        #expect(abs(rects[6].width * rects[6].height - 10_000) < 0.01)

        #expect(SquarifiedTreemapLayout.rects(weights: [], in: CGSize(width: 10, height: 10)).isEmpty)
        #expect(SquarifiedTreemapLayout.rects(weights: [1, 2], in: .zero) == [.zero, .zero])
        #expect(SquarifiedTreemapLayout.rects(weights: [1, 2], in: CGSize(width: CGFloat.infinity, height: 100)) == [.zero, .zero])
        #expect(SquarifiedTreemapLayout.rects(weights: [1, 2], in: CGSize(width: 100, height: 100), ratio: .infinity) == [.zero, .zero])
        #expect(SquarifiedTreemapLayout.rects(weights: [1, 2], in: CGSize(width: 100, height: 100), ratio: 0) == [.zero, .zero])
    }

    @Test
    func squarifiedSurvivesFloatingPointDriftAndExtremeScaleWeights() {
        let driftWeights = [1e15] + Array(repeating: 0.3, count: 100)
        let driftRects = SquarifiedTreemapLayout.rects(weights: driftWeights, in: Self.heatmapSize)
        let bounds = CGRect(origin: .zero, size: Self.heatmapSize).insetBy(dx: -0.001, dy: -0.001)

        #expect(driftRects.count == driftWeights.count)
        #expect(driftRects.allSatisfy { rect in
            rect.origin.x.isFinite && rect.origin.y.isFinite
                && rect.width > 0 && rect.height > 0
                && bounds.contains(rect)
        })

        for extreme in [1e155, 1e-200] {
            let rects = SquarifiedTreemapLayout.rects(
                weights: [extreme, extreme, extreme, extreme],
                in: Self.heatmapSize
            )
            // Four equal weights in 528x206 squarify into a 2x2 grid (264x103 each), not 4 horizontal stripes.
            #expect(rects.allSatisfy { abs($0.width - 264) < 0.1 && abs($0.height - 103) < 0.1 })
        }
    }

    // MARK: - Payload

    @Test
    func tilesSortByAbsoluteMoveTieBreakAndSkipInvalidMembers() {
        let tiles = ThemeSharePayload.tiles(
            members: [
                member("AAPL", -0.28),
                member("NVDA", 1.71),
                member("MSFT", -1.71),
                member("XYZ", nil),
                member("NAN", .nan),
                member("INF", .infinity),
                member("TSLA", -0.62)
            ],
            limit: ThemeSharePayload.maximumTileCount
        )

        #expect(tiles.map(\.label) == ["MSFT", "NVDA", "TSLA", "AAPL"])
        #expect(tiles.map(\.changePercent) == [-1.71, 1.71, -0.62, -0.28])
        #expect(ThemeSharePayload.tiles(members: [member("XYZ", nil), member("BAD", .nan)], limit: 24).isEmpty)
    }

    @Test
    func tilesFoldPastLimitAndKeepExactCapUnfolded() {
        let twentyFour = (1...24).map { member("S\($0)", Double($0)) }
        let exact = ThemeSharePayload.tiles(members: twentyFour, limit: 24)
        #expect(exact.count == 24)
        #expect(exact.last?.label == "S1")

        let twentyFive = (1...25).map { member("S\($0)", Double($0)) }
        let foldedTwentyFive = ThemeSharePayload.tiles(members: twentyFive, limit: 24)
        #expect(foldedTwentyFive.count == 24)
        #expect(foldedTwentyFive.last == ThemeShareTile(label: "+2", changePercent: nil))

        let thirty = (1...30).map { member("S\($0)", Double($0)) }
        let foldedThirty = ThemeSharePayload.tiles(members: thirty, limit: 24)
        #expect(foldedThirty.count == 24)
        #expect(foldedThirty.first?.label == "S30")
        #expect(foldedThirty.last == ThemeShareTile(label: "+7", changePercent: nil))
    }

    @Test
    func weightsFloorQuietMembersAndStayEqualWhenNothingMoved() {
        let tiles = [
            ThemeShareTile(label: "NVDA", changePercent: 2),
            ThemeShareTile(label: "TSLA", changePercent: -1),
            ThemeShareTile(label: "MSFT", changePercent: 0.1),
            ThemeShareTile(label: "+3", changePercent: nil)
        ]

        #expect(ThemeSharePayload.largestMove(in: tiles) == 2)
        #expect(ThemeSharePayload.weights(for: tiles) == [2, 1, 0.5, 0.5])

        let flat = [ThemeShareTile(label: "A", changePercent: 0), ThemeShareTile(label: "B", changePercent: 0)]
        #expect(ThemeSharePayload.weights(for: flat) == [1, 1])
    }

    @Test
    func briefRequiresMatchingNonEmptySessionDates() {
        let zh = Locale(identifier: "zh-Hans")
        let en = Locale(identifier: "en")

        let sameSession = ThemeSharePayload.brief(
            from: brief(sessionDateISO: "2026-12-07"),
            quoteSessionDateISO: "2026-12-07",
            locale: zh
        )
        #expect(sameSession?.headline == "超大市值股小幅收高")
        #expect(sameSession?.analysis == "12 只成分股中 10 只上涨。")
        #expect(sameSession?.slot == .postMarket)

        let englishSameSession = ThemeSharePayload.brief(
            from: brief(sessionDateISO: "2026-12-07"),
            quoteSessionDateISO: "2026-12-07",
            locale: en
        )
        #expect(englishSameSession?.headline == "Mega caps edge higher")
        #expect(englishSameSession?.analysis == "Ten of twelve members rose.")

        #expect(ThemeSharePayload.brief(
            from: brief(sessionDateISO: "2026-12-04"),
            quoteSessionDateISO: "2026-12-07",
            locale: zh
        ) == nil)
        #expect(ThemeSharePayload.brief(from: brief(sessionDateISO: nil), quoteSessionDateISO: "2026-12-07", locale: zh) == nil)
        #expect(ThemeSharePayload.brief(from: brief(sessionDateISO: "2026-12-07"), quoteSessionDateISO: nil, locale: zh) == nil)
        #expect(ThemeSharePayload.brief(from: brief(sessionDateISO: " "), quoteSessionDateISO: " ", locale: zh) == nil)
        #expect(ThemeSharePayload.brief(
            from: brief(sessionDateISO: "2026-12-07", driverEn: "", driverZh: ""),
            quoteSessionDateISO: "2026-12-07",
            locale: zh
        ) == nil)
        #expect(ThemeSharePayload.brief(from: nil, quoteSessionDateISO: "2026-12-07", locale: zh) == nil)
    }

    @Test
    func sessionDateTextUsesTradingDateAndRejectsInvalidStrings() throws {
        let zh = Locale(identifier: "zh-Hans")
        #expect(ThemeSharePayload.sessionDateText(iso: "2026-12-07", locale: zh) == "2026年12月7日")

        // 2026-12-08 00:11 in Shanghai is still 2026-12-07 in New York.
        let lateNightInAsia = try #require(ISO8601DateFormatter().date(from: "2026-12-07T16:11:00Z"))
        let expectedFallback = "2026年12月7日"
        #expect(ThemeSharePayload.sessionDateText(iso: nil, locale: zh, now: lateNightInAsia) == expectedFallback)

        for invalid in ["2026-02-30", "2026-13-45", "2026-00-00", "bad-2026-12-07", "-2026-12-07", "26-12-07", "", "not-a-date"] {
            #expect(ThemeSharePayload.sessionDateText(iso: invalid, locale: zh, now: lateNightInAsia) == expectedFallback)
        }
    }

    @Test
    func percentFormattingDirectionAndPaletteAgreeAtZeroBoundary() {
        for tiny in [-0.004, -0.001, -0.0, 0.0, 0.001, 0.004] {
            #expect(ThemeSharePayload.normalizedPercent(tiny) == 0)
            #expect(ThemeSharePayload.direction(for: tiny) == .neutral)
            #expect(ThemeSharePayload.formattedPercent(tiny) == "0.00%")
        }

        #expect(ThemeSharePayload.direction(for: -0.006) == .negative)
        #expect(ThemeSharePayload.formattedPercent(-0.006) == "-0.01%")
        #expect(ThemeSharePayload.direction(for: 0.006) == .positive)
        #expect(ThemeSharePayload.formattedPercent(0.006) == "+0.01%")
        #expect(ThemeSharePayload.formattedPercent(nil) == AppFormatter.placeholder)
        #expect(AppFormatter.signedPercent(-0.00001) == "+0.00%")

        let lightPalette = ThemeShareHeatPalette(colorScheme: .light)
        let darkPalette = ThemeShareHeatPalette(colorScheme: .dark)
        // Tiny negative or flat values map to the neutral flat color, not green or red.
        #expect(lightPalette.rgb(changePercent: -0.001, smallestMove: 0, largestMove: 2.0) == lightPalette.rgb(changePercent: 0, smallestMove: 0, largestMove: 2.0))
        #expect(lightPalette.rgb(changePercent: 0, smallestMove: 0, largestMove: 2.0) != lightPalette.rgb(changePercent: 0.5, smallestMove: 0, largestMove: 2.0))

        for palette in [lightPalette, darkPalette] {
            let samples: [Double?] = [nil, -2.0, -1.0, -0.1, 0.0, 0.1, 1.0, 2.0]
            for value in samples {
                let contrast = palette.rgb(changePercent: value, smallestMove: 0, largestMove: 2.0).contrastAgainstWhite
                #expect(contrast >= 4.5)
            }
        }
    }

    @Test
    func heatShadesStepAcrossTheCardsOwnRangeOfMoves() {
        // An all-up theme: shades spread between its smallest and largest move instead of bunching at the top.
        let moves: [Double] = [4.88, 4.57, 3.57, 3.39, 3.19, 3.15, 1.46]
        let steps = moves.map { ThemeShareHeatPalette.step(changePercent: $0, smallestMove: 1.46, largestMove: 4.88) }
        #expect(steps == [4, 4, 3, 2, 2, 2, 0])

        // Direction never changes the step, only the hue.
        #expect(ThemeShareHeatPalette.step(changePercent: -4.88, smallestMove: 1.46, largestMove: 4.88) == 4)
        // Identical moves, or a single member, sit in the middle shade.
        #expect(ThemeShareHeatPalette.step(changePercent: 2, smallestMove: 2, largestMove: 2) == 2)

        for scheme in [ColorScheme.light, .dark] {
            let palette = ThemeShareHeatPalette(colorScheme: scheme)
            for sign in [1.0, -1.0] {
                let shades = [0.1, 0.5, 0.9, 1.3, 1.9].map {
                    palette.rgb(changePercent: sign * $0, smallestMove: 0, largestMove: 2)
                }
                #expect(Set(shades.map { "\($0.red)-\($0.green)-\($0.blue)" }).count == ThemeShareHeatPalette.stepCount)
                #expect(shades.allSatisfy { $0.contrastAgainstWhite >= 4.5 })
            }
        }
    }

    @Test
    @MainActor
    func renderedPosterProducesExpectedImageAcrossCountsAndColorSchemes() {
        let zh = Locale(identifier: "zh-Hans")
        let matchedBrief = brief(sessionDateISO: "2026-12-07")
        let cases: [(members: [ThemeMember], brief: CloudThemeBrief?, expectedTileCap: Int)] = [
            ([], nil, 0),
            ([member("NVDA", 2.4)], matchedBrief, 1),
            ([member("NVDA", 2.4), member("AAPL", -1.1), member("BRK.B", 0.0)], matchedBrief, 3),
            ((1...30).map { member("SYM\($0)", Double($0) * 0.4) }, matchedBrief, ThemeSharePayload.compactMaximumTileCount),
            ((1...30).map { member("SYM\($0)", Double($0) * 0.4) }, nil, ThemeSharePayload.maximumTileCount)
        ]

        for testCase in cases {
            let summary = quoteSummary()
            let payload = ThemeSharePayload(
                theme: theme(name: "Artificial Intelligence & Cloud Infrastructure Leaders", quote: summary),
                quote: summary,
                members: testCase.members,
                cloudBrief: testCase.brief,
                locale: zh
            )
            #expect(payload.tiles.count == testCase.expectedTileCap)

            for scheme in [ColorScheme.light, ColorScheme.dark] {
                let rendered = ThemeShareSheet.makeRenderedImage(payload: payload, locale: zh, colorScheme: scheme)
                #expect(rendered != nil)
                #expect(rendered?.image.size == CGSize(width: 600, height: 800))
                #expect(rendered?.image.scale == 2.0)
                #expect(!(rendered?.pngData.isEmpty ?? true))
            }
        }
    }

    @Test
    func sessionFollowsTheLatestPriceTimeNotTheMomentOfSharing() throws {
        let iso = ISO8601DateFormatter()
        func date(_ text: String) throws -> Date { try #require(iso.date(from: text)) }

        // Tuesday 2026-12-08, New York is UTC-5. No calendar: standard hours stand in.
        let preMarket = try date("2026-12-08T13:00:00Z")   // 08:00 ET
        let midSession = try date("2026-12-08T17:00:00Z")  // 12:00 ET
        let afterHours = try date("2026-12-08T22:30:00Z")  // 17:30 ET
        let overnight = try date("2026-12-09T03:00:00Z")   // 22:00 ET
        let nextMorning = try date("2026-12-09T08:00:00Z")

        #expect(ThemeShareSession.resolve(priceAsOf: preMarket, capturedAt: preMarket, intervals: []) == .preMarket)
        #expect(ThemeShareSession.resolve(priceAsOf: midSession, capturedAt: midSession, intervals: []) == .regular)
        // A regular-session price read after the bell is the close, however late the card is made.
        #expect(ThemeShareSession.resolve(priceAsOf: midSession, capturedAt: nextMorning, intervals: []) == .closed)
        #expect(ThemeShareSession.resolve(priceAsOf: afterHours, capturedAt: nextMorning, intervals: []) == .afterHours)
        #expect(ThemeShareSession.resolve(priceAsOf: overnight, capturedAt: nextMorning, intervals: []) == .overnight)

        // No price time, or a weekend one: no label rather than a guess.
        #expect(ThemeShareSession.resolve(priceAsOf: nil, capturedAt: nextMorning, intervals: []) == nil)
        let saturday = try date("2026-12-12T17:00:00Z")
        #expect(ThemeShareSession.resolve(priceAsOf: saturday, capturedAt: saturday, intervals: []) == nil)

        // The exchange calendar wins over standard hours: on an early-close day 14:00 ET is after hours.
        let earlyClose = [
            MarketSessionInterval(session: .regular, start: try date("2026-12-24T14:30:00Z"), end: try date("2026-12-24T18:00:00Z"), marketDate: "2026-12-24"),
            MarketSessionInterval(session: .afterHours, start: try date("2026-12-24T18:00:00Z"), end: try date("2026-12-24T22:00:00Z"), marketDate: "2026-12-24")
        ]
        let twoPM = try date("2026-12-24T19:00:00Z")
        #expect(ThemeShareSession.resolve(priceAsOf: twoPM, capturedAt: twoPM, intervals: earlyClose) == .afterHours)
        let noon = try date("2026-12-24T17:00:00Z")
        #expect(ThemeShareSession.resolve(priceAsOf: noon, capturedAt: twoPM, intervals: earlyClose) == .closed)
    }
}
