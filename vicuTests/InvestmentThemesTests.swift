import Foundation
import Testing
@testable import vicu

struct InvestmentThemesTests {
    @Test
    func decodesListThemesConnectJSONResponse() throws {
        let json = """
        {
          "themes": [
            {
              "id": "theme-1",
              "slug": "optical-modules",
              "name": "Optical modules",
              "nameZh": "光模块",
              "description": "Optical transceivers and lasers.",
              "descriptionZh": "连接 GPU 的光模块与激光器。",
              "memberCount": 7,
              "quote": {
                "changePercent": 3.82,
                "advancers": 6,
                "decliners": 1,
                "quotedCount": 7,
                "memberCount": 7,
                "sessionDateIso": "2026-12-02"
              }
            }
          ]
        }
        """

        let decoded = try JSONDecoder().decode(ListThemesResponseDTO.self, from: Data(json.utf8))
        #expect(decoded.themes.count == 1)

        let theme = decoded.themes[0].toDomain()
        #expect(theme.slug == "optical-modules")
        #expect(theme.localizedName(locale: Locale(identifier: "zh-Hans")) == "光模块")
        #expect(theme.localizedName(locale: Locale(identifier: "en")) == "Optical modules")
        #expect(theme.quote?.advancers == 6)
        #expect(theme.quote?.decliners == 1)
        #expect(theme.quote?.unchanged == 0)
        #expect(theme.quote?.sessionDateISO == "2026-12-02")
        #expect(theme.quote?.isPartialQuote == false)
        #expect(abs((theme.quote?.changeFraction ?? 0) - 0.0382) < 0.00001)
    }

    @Test
    func decodesGetThemeAndRecomputesLiveQuotes() throws {
        let json = """
        {
          "theme": {
            "id": "theme-1",
            "slug": "memory-storage",
            "name": "Memory and storage",
            "nameZh": "存储",
            "memberCount": 2
          },
          "members": [
            {
              "symbol": "mu",
              "name": "Micron Technology",
              "exchange": "NASDAQ",
              "fractionable": true,
              "note": "DRAM, HBM, NAND",
              "quote": {
                "price": 110.0,
                "previousClose": 100.0,
                "changePercent": 10.0,
                "sessionDateIso": "2026-12-02"
              }
            },
            {
              "symbol": "STX",
              "name": "Seagate Technology",
              "exchange": "NASDAQ",
              "fractionable": true,
              "note": "Hard drives",
              "quote": {
                "price": 95.0,
                "previousClose": 100.0,
                "changePercent": -5.0,
                "sessionDateIso": "2026-12-02"
              }
            }
          ]
        }
        """

        let response = try JSONDecoder().decode(GetThemeResponseDTO.self, from: Data(json.utf8))
        let theme = try #require(response.theme?.toDomain())
        let members = response.members.map { $0.toDomain() }
        let detail = InvestmentThemeDetail(theme: theme, members: members)

        #expect(detail.members.first?.symbol == "MU")
        #expect(detail.members.first?.trimmedNote == "DRAM, HBM, NAND")

        let summary = try #require(detail.recomputedQuoteSummary())
        #expect(abs(summary.changePercent - 2.5) < 0.001)
        #expect(summary.advancers == 1)
        #expect(summary.decliners == 1)
        #expect(summary.quotedCount == 2)
    }

    @Test
    func localMarketIntelligenceComputesPortfolioExposureAndPulse() async throws {
        let themes = [
            InvestmentTheme(
                id: "1",
                slug: "optical-modules",
                name: "Optical modules",
                nameZh: "光模块",
                memberCount: 7,
                quote: ThemeQuoteSummary(
                    changePercent: 3.82,
                    advancers: 6,
                    decliners: 1,
                    unchanged: 0,
                    quotedCount: 7,
                    memberCount: 7,
                    sessionDateISO: "2026-12-02",
                    priceAsOf: nil,
                    updatedAt: nil
                )
            ),
            InvestmentTheme(
                id: "2",
                slug: "crypto",
                name: "Crypto stocks",
                nameZh: "加密货币概念",
                memberCount: 6,
                quote: ThemeQuoteSummary(
                    changePercent: -2.38,
                    advancers: 0,
                    decliners: 6,
                    unchanged: 0,
                    quotedCount: 6,
                    memberCount: 6,
                    sessionDateISO: "2026-12-02",
                    priceAsOf: nil,
                    updatedAt: nil
                )
            )
        ]

        let positionJSON = """
        [
          {
            "symbol": "COHR",
            "asset_class": "us_equity",
            "qty": "10",
            "market_value": "1200.00",
            "unrealized_pl": "100.00",
            "current_price": "120.00"
          }
        ]
        """
        let positions = try JSONDecoder().decode([AlpacaPosition].self, from: Data(positionJSON.utf8))

        let service = LocalMarketIntelligenceService()
        let exposures = service.computePortfolioExposures(
            positions: positions,
            themes: themes,
            detailsBySlug: [:]
        )

        #expect(exposures.count == 1)
        #expect(exposures[0].theme.slug == "optical-modules")
        #expect(exposures[0].matchedSymbols == ["COHR"])
        #expect(abs(exposures[0].portfolioWeightFraction - 1.0) < 0.0001)

        let pulse = service.buildPulse(
            overview: nil,
            themes: themes,
            exposures: exposures,
            locale: Locale(identifier: "zh-Hans")
        )
        #expect(pulse.leadingTheme?.slug == "optical-modules")
        #expect(pulse.laggingTheme?.slug == "crypto")
        #expect(pulse.breadthSummary == "1/2 主题上涨")

        let reply = await service.respond(
            to: "我的持仓受哪些主题影响？",
            overview: nil,
            themes: themes,
            focusedTheme: nil,
            exposures: exposures,
            locale: Locale(identifier: "zh-Hans")
        )
        #expect(reply.text.contains("光模块"))
        #expect(reply.actions.contains(where: { $0.destination == .theme(slug: "optical-modules") }))
    }

    @Test
    func decodesCloudMarketPulseAndThemeBriefConnectJSON() throws {
        let pulseJSON = """
        {
          "pulse": {
            "sessionDateIso": "2026-12-02",
            "risingThemes": 14,
            "totalThemes": 19,
            "summaryEn": "AI infrastructure leads while crypto lags.",
            "summaryZh": "AI 算力基建领涨，加密概念承压。",
            "leadingSlug": "optical-modules",
            "laggingSlug": "crypto",
            "suggestedPromptsEn": ["Why is optical leading?"],
            "suggestedPromptsZh": ["光模块为何领涨？"]
          }
        }
        """
        let pulseResp = try JSONDecoder().decode(GetMarketPulseResponseDTO.self, from: Data(pulseJSON.utf8))
        let pulse = try #require(pulseResp.pulse?.toDomain())
        #expect(pulse.risingThemes == 14)
        #expect(pulse.totalThemes == 19)
        #expect(pulse.localizedSummary(locale: Locale(identifier: "zh-Hans")) == "AI 算力基建领涨，加密概念承压。")
        #expect(pulse.localizedSummary(locale: Locale(identifier: "en")) == "AI infrastructure leads while crypto lags.")

        let briefJSON = """
        {
          "brief": {
            "slug": "optical-modules",
            "sessionDateIso": "2026-12-02",
            "driverEn": "Data center interconnect demand.",
            "driverZh": "数据中心光互联需求驱动。",
            "breadthEn": "6 advancing, 1 declining.",
            "breadthZh": "6 涨 1 跌。",
            "riskEn": "",
            "riskZh": "",
            "mode": "THEME_BRIEF_MODE_MOVE",
            "changePercent": 3.8,
            "sources": [
              {"headline": "Coherent raises guidance", "source": "benzinga", "url": "https://example.com/a", "symbols": ["COHR"], "publishedAt": "2026-12-02T21:00:00Z"},
              {"headline": "  ", "url": "javascript:alert(1)"}
            ]
          }
        }
        """
        let briefResp = try JSONDecoder().decode(GetThemeBriefResponseDTO.self, from: Data(briefJSON.utf8))
        let brief = try #require(briefResp.brief?.toDomain())
        let snapshot = brief.toBriefSnapshot(locale: Locale(identifier: "zh-Hans"))
        #expect(snapshot.headline == "数据中心光互联需求驱动。")
        #expect(snapshot.analysis == "6 涨 1 跌。")
        #expect(snapshot.watch == nil)
        #expect(snapshot.mode == .move)
        #expect(snapshot.sources.map(\.headline) == ["Coherent raises guidance"])
        #expect(snapshot.sources.first?.url?.host == "example.com")

        #expect(!brief.isFromOtherSession(than: "2026-12-02"))
        #expect(brief.isFromOtherSession(than: "2026-12-03"))
        #expect(!brief.isFromOtherSession(than: nil))
    }

    @Test
    func themeBriefDecodesItsSlotAndNextScheduledUpdate() throws {
        let json = """
        {"brief":{"slug":"crypto","sessionDateIso":"2026-12-04","driverZh":"盘前走高","mode":"THEME_BRIEF_MODE_SUMMARY",
        "generatedAt":"2026-12-04T14:00:05Z","slot":"THEME_BRIEF_SLOT_PRE_MARKET","nextUpdateAt":"2026-12-04T15:00:00Z",
        "pointsEn":["COIN: amicus brief filed","MSTR: no news"],"pointsZh":["COIN：加州加入法庭之友意见书"," "]}}
        """
        let brief = try #require(try JSONDecoder().decode(GetThemeBriefResponseDTO.self, from: Data(json.utf8)).brief?.toDomain())
        #expect(brief.slot == .preMarket)
        #expect(brief.nextUpdateAt == Date(timeIntervalSince1970: 1_796_396_400))
        #expect(brief.toBriefSnapshot(locale: Locale(identifier: "zh-Hans")).slot == .preMarket)
        // Points follow the locale and fall back to English when a translation is missing.
        #expect(brief.toBriefSnapshot(locale: Locale(identifier: "zh-Hans")).points == ["COIN：加州加入法庭之友意见书"])
        #expect(brief.toBriefSnapshot(locale: Locale(identifier: "en")).points == ["COIN: amicus brief filed", "MSTR: no news"])
        #expect(brief.toBriefSnapshot(locale: Locale(identifier: "en")).nextUpdateAt == brief.nextUpdateAt)

        // A server that predates slots sends neither field.
        let legacy = try #require(try JSONDecoder().decode(
            GetThemeBriefResponseDTO.self,
            from: Data(#"{"brief":{"slug":"crypto","driverZh":"x","slot":"THEME_BRIEF_SLOT_SOMETHING_NEW"}}"#.utf8)
        ).brief?.toDomain())
        #expect(legacy.slot == nil)
        #expect(legacy.nextUpdateAt == nil)
        #expect(legacy.toBriefSnapshot(locale: Locale(identifier: "zh-Hans")).points.isEmpty)
    }

    @Test
    func themeBriefRefreshWaitsForTheScheduleInsteadOfPolling() {
        let slotAt = Date(timeIntervalSince1970: 1_796_396_400)
        func brief(generatedAt: Date, next: Date?, session: String = "2026-12-04") -> CloudThemeBrief {
            CloudThemeBrief(
                slug: "crypto", sessionDateISO: session, driverEn: "", driverZh: "x", breadthEn: "", breadthZh: "",
                riskEn: "", riskZh: "", generatedAt: generatedAt, mode: .summary, changePercent: 1.0,
                slot: .intraday, nextUpdateAt: next
            )
        }
        let current = brief(generatedAt: slotAt.addingTimeInterval(-1790), next: slotAt)

        // Nothing is pending merely because the quote moved: only a missing
        // brief, a new session, or a slot that has passed without its brief.
        #expect(ThemeBriefRefreshPolicy.isPending(brief: nil, quoteSessionDateISO: "2026-12-04", awaitedSlotAt: nil))
        #expect(!ThemeBriefRefreshPolicy.isPending(brief: current, quoteSessionDateISO: "2026-12-04", awaitedSlotAt: nil))
        #expect(ThemeBriefRefreshPolicy.isPending(brief: current, quoteSessionDateISO: "2026-12-07", awaitedSlotAt: nil))
        #expect(ThemeBriefRefreshPolicy.isPending(brief: current, quoteSessionDateISO: "2026-12-04", awaitedSlotAt: slotAt))
        let landed = brief(generatedAt: slotAt.addingTimeInterval(12), next: slotAt.addingTimeInterval(1800))
        #expect(!ThemeBriefRefreshPolicy.isPending(brief: landed, quoteSessionDateISO: "2026-12-04", awaitedSlotAt: slotAt))

        // Idle: sleep until just after the next scheduled write, within bounds.
        let tenMinutesBefore = slotAt.addingTimeInterval(-600)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: current, now: tenMinutesBefore) == 600 + ThemeBriefRefreshPolicy.scheduleSlack)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: current, now: slotAt.addingTimeInterval(-3 * 86_400)) == ThemeBriefRefreshPolicy.maxIdle)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: current, now: slotAt.addingTimeInterval(300)) == ThemeBriefRefreshPolicy.pendingInterval)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: brief(generatedAt: slotAt, next: nil), now: slotAt) == ThemeBriefRefreshPolicy.unscheduledIdle)
        #expect(ThemeBriefRefreshPolicy.idleDelay(brief: nil, now: slotAt) == 60)
    }

    @Test
    func copilotAnswersThemeQuestionsFromNewsBriefAndAdmitsWhenThereIsNone() async {
        let service = LocalMarketIntelligenceService()
        let locale = Locale(identifier: "zh-Hans")
        let theme = InvestmentTheme(
            id: "t1",
            slug: "cybersecurity",
            name: "Cybersecurity",
            nameZh: "网络安全",
            quote: ThemeQuoteSummary.testValue(changePercent: 4.2, sessionDateISO: "2026-12-03")
        )
        let brief = CloudThemeBrief(
            slug: "cybersecurity",
            sessionDateISO: "2026-12-03",
            driverEn: "",
            driverZh: "CRWD 财报超预期带动板块走强",
            breadthEn: "",
            breadthZh: "CRWD 上调全年指引，同业跟随重估。",
            riskEn: "",
            riskZh: "",
            generatedAt: nil,
            mode: .move,
            changePercent: 4.2
        )

        #expect(service.matchedTheme(in: "网络安全今天为什么涨？", themes: [theme], focusedTheme: nil)?.slug == "cybersecurity")

        let grounded = await service.respond(
            to: "网络安全今天为什么涨？",
            overview: nil,
            themes: [theme],
            focusedTheme: nil,
            exposures: [],
            themeBriefs: ["cybersecurity": brief],
            locale: locale
        )
        #expect(grounded.text.contains("CRWD 上调全年指引"))
        #expect(!grounded.text.contains("暂时没有"))

        let ungrounded = await service.respond(
            to: "网络安全今天为什么涨？",
            overview: nil,
            themes: [theme],
            focusedTheme: nil,
            exposures: [],
            locale: locale
        )
        #expect(ungrounded.text.contains("暂时没有这个主题的新闻解读"))

        let stale = CloudThemeBrief(
            slug: brief.slug, sessionDateISO: "2026-12-02", driverEn: "", driverZh: brief.driverZh,
            breadthEn: "", breadthZh: brief.breadthZh, riskEn: "", riskZh: "", generatedAt: nil, mode: .move
        )
        let staleReply = await service.respond(
            to: "网络安全今天为什么涨？",
            overview: nil,
            themes: [theme],
            focusedTheme: nil,
            exposures: [],
            themeBriefs: ["cybersecurity": stale],
            locale: locale
        )
        #expect(staleReply.text.contains("暂时没有这个主题的新闻解读"))
    }

    @Test
    func themeBriefModeMatchesServerThresholds() {
        #expect(ThemeBriefMode.resolve(themeChangePercent: 0.4, memberChangePercents: [1, -0.5]) == .summary)
        #expect(ThemeBriefMode.resolve(themeChangePercent: -1.6, memberChangePercents: []) == .move)
        #expect(ThemeBriefMode.resolve(themeChangePercent: 0.2, memberChangePercents: [4.2]) == .move)
    }
}

private extension ThemeQuoteSummary {
    static func testValue(changePercent: Double, sessionDateISO: String) -> ThemeQuoteSummary {
        ThemeQuoteSummary(
            changePercent: changePercent,
            advancers: 1,
            decliners: 0,
            unchanged: 0,
            quotedCount: 1,
            memberCount: 1,
            sessionDateISO: sessionDateISO,
            priceAsOf: nil,
            updatedAt: nil
        )
    }
}
