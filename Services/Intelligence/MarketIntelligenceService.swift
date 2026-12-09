import Foundation

protocol MarketIntelligenceServicing: Sendable {
    func buildPulse(
        overview: MarketOverview?,
        themes: [InvestmentTheme],
        exposures: [PortfolioThemeExposure],
        locale: Locale
    ) -> MarketPulseSnapshot

    func computePortfolioExposures(
        positions: [Holding],
        themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail],
        currencyCode: String
    ) -> [PortfolioThemeExposure]

    func buildThemeBrief(
        detail: InvestmentThemeDetail,
        locale: Locale
    ) -> ThemeBriefSnapshot
}

extension MarketIntelligenceServicing {
    func computePortfolioExposures(
        positions: [Holding],
        themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail]
    ) -> [PortfolioThemeExposure] {
        computePortfolioExposures(
            positions: positions,
            themes: themes,
            detailsBySlug: detailsBySlug,
            currencyCode: "USD"
        )
    }
}

/// Deterministic L1 market intelligence engine.
/// Produces calm, fact-grounded market pulse summaries, portfolio-to-theme exposure attribution,
/// theme briefs, and contextual Market Copilot replies with zero latency.
/// Conforms to `MarketIntelligenceServicing` so L2/L3 cloud LLM services can augment or replace it cleanly.
struct LocalMarketIntelligenceService: MarketIntelligenceServicing {
    /// Curated fallback membership index mirroring `vicu-server` catalog slugs so L1 portfolio exposure
    /// works immediately on frame 0 even before individual `GetTheme` details are opened.
    static let fallbackSymbolsBySlug: [String: [String]] = [
        "magnificent-7": ["AAPL", "MSFT", "GOOGL", "AMZN", "NVDA", "META", "TSLA"],
        "largest-companies": ["NVDA", "MSFT", "AAPL", "GOOGL", "AMZN", "META", "AVGO", "TSM", "TSLA", "BRK.B", "LLY", "JPM"],
        "memory-storage": ["MU", "SNDK", "WDC", "STX", "NTAP"],
        "optical-modules": ["COHR", "LITE", "FN", "AAOI", "CIEN", "CRDO", "MRVL"],
        "ai-chips": ["NVDA", "AMD", "AVGO", "TSM", "MRVL", "ARM", "QCOM", "ALAB"],
        "semiconductor-equipment": ["ASML", "AMAT", "LRCX", "KLAC", "TER", "ONTO"],
        "ai-servers": ["ANET", "DELL", "SMCI", "CLS", "VRT"],
        "ai-power": ["VST", "CEG", "NRG", "TLN", "GEV", "ETN"],
        "nuclear": ["CEG", "CCJ", "LEU", "BWXT", "OKLO", "SMR"],
        "cybersecurity": ["CRWD", "PANW", "FTNT", "ZS", "NET", "OKTA"],
        "ai-software": ["PLTR", "MSFT", "NOW", "SNOW", "CRM", "ADBE"],
        "quantum-computing": ["IONQ", "RGTI", "QBTS", "QUBT", "IBM", "GOOGL"],
        "crypto": ["COIN", "HOOD", "MSTR", "MARA", "RIOT", "CLSK"],
        "electric-vehicles": ["TSLA", "RIVN", "LCID", "LI", "NIO", "XPEV"],
        "china-internet": ["BABA", "PDD", "JD", "BIDU", "NTES", "TCOM", "BILI"],
        "weight-loss-drugs": ["LLY", "NVO", "AMGN", "VKTX"],
        "defense": ["LMT", "RTX", "NOC", "GD", "LHX", "PLTR"],
        "robotics": ["ISRG", "ROK", "SYM", "TER", "TSLA", "NVDA"],
        "space": ["RKLB", "ASTS", "PL", "LUNR"]
    ]

    func buildPulse(
        overview: MarketOverview?,
        themes: [InvestmentTheme],
        exposures: [PortfolioThemeExposure],
        locale: Locale
    ) -> MarketPulseSnapshot {
        let quotedThemes = themes.compactMap { theme -> (InvestmentTheme, ThemeQuoteSummary)? in
            guard let quote = theme.quote else { return nil }
            return (theme, quote)
        }

        let sortedByChange = quotedThemes.sorted { $0.1.changePercent > $1.1.changePercent }
        let topLeader = sortedByChange.first
        let topLaggard = sortedByChange.last

        let risingThemesCount = quotedThemes.filter { $0.1.changePercent > 0.0001 }.count
        let totalThemesCount = quotedThemes.count

        let breadthSummary: String
        if totalThemesCount > 0 {
            breadthSummary = L10n.format("markets.intel.breadth_themes_up", locale: locale, "\(risingThemesCount)", "\(totalThemesCount)")
        } else if let overview {
            let positiveIndices = overview.indexQuotes.filter { ($0.percentChange ?? 0) > 0 }.count
            let totalIndices = overview.indexQuotes.count
            breadthSummary = L10n.format("markets.intel.breadth_indices_up", locale: locale, "\(positiveIndices)", "\(max(totalIndices, 1))")
        } else {
            breadthSummary = L10n.string("markets.intel.breadth_live", locale: locale)
        }

        let leadingMover: MarketPulseMover? = topLeader.map { theme, quote in
            MarketPulseMover(
                slug: theme.slug,
                title: theme.localizedName(locale: locale),
                changeFraction: quote.changeFraction,
                isPositive: quote.isPositive
            )
        }
        let laggingMover: MarketPulseMover? = (topLaggard != nil && topLaggard?.0.slug != topLeader?.0.slug)
            ? topLaggard.map { theme, quote in
                MarketPulseMover(
                    slug: theme.slug,
                    title: theme.localizedName(locale: locale),
                    changeFraction: quote.changeFraction,
                    isPositive: quote.isPositive
                )
            }
            : nil

        let summaryText = Self.composeEditorialSummary(
            overview: overview,
            sortedThemes: sortedByChange,
            risingCount: risingThemesCount,
            totalCount: totalThemesCount,
            locale: locale
        )

        var prompts: [String] = []
        if let leader = leadingMover {
            prompts.append(
                L10n.format("markets.intel.prompt_why_leading", locale: locale, "\(leader.title)")
            )
        }
        if let laggard = laggingMover {
            prompts.append(
                L10n.format("markets.intel.prompt_why_lagging", locale: locale, "\(laggard.title)")
            )
        }
        if !exposures.isEmpty {
            prompts.append(
                L10n.string("markets.intel.prompt_portfolio_themes", locale: locale)
            )
        } else {
            prompts.append(
                L10n.string("markets.intel.prompt_leaders_laggards", locale: locale)
            )
        }

        return MarketPulseSnapshot(
            generatedAt: Date(),
            engineMode: .localQuant,
            breadthSummary: breadthSummary,
            summaryText: summaryText,
            leadingTheme: leadingMover,
            laggingTheme: laggingMover,
            suggestedPrompts: prompts
        )
    }

    func computePortfolioExposures(
        positions: [Holding],
        themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail],
        currencyCode: String = "USD"
    ) -> [PortfolioThemeExposure] {
        let scopedPositions = positions.inCurrency(currencyCode)
        guard !scopedPositions.isEmpty, !themes.isEmpty else {
            return []
        }

        var valueBySymbol: [String: Decimal] = [:]
        var totalGrossValue: Decimal = 0

        for position in scopedPositions where position.assetCategory != .option {
            let symbol = position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !symbol.isEmpty else { continue }
            guard let marketValue = NumberParser.decimal(from: position.marketValue) else { continue }
            let absMV = abs(marketValue)
            guard absMV > 0 else { continue }
            valueBySymbol[symbol, default: 0] += absMV
            totalGrossValue += absMV
        }

        guard totalGrossValue > 0 else {
            return []
        }

        var exposures: [PortfolioThemeExposure] = []
        for theme in themes {
            let memberSymbols = resolvedMemberSymbols(for: theme, detailsBySlug: detailsBySlug)
            guard !memberSymbols.isEmpty else { continue }

            var matched: [(symbol: String, value: Decimal)] = []
            for symbol in memberSymbols {
                if let value = valueBySymbol[symbol], value > 0 {
                    matched.append((symbol, value))
                }
            }
            guard !matched.isEmpty else { continue }

            matched.sort { $0.value > $1.value }
            let matchedTotal = matched.reduce(Decimal.zero) { $0 + $1.value }
            let rawWeight = NSDecimalNumber(decimal: matchedTotal / totalGrossValue).doubleValue
            let weight = min(max(rawWeight, 0), 1)
            exposures.append(
                PortfolioThemeExposure(
                    theme: theme,
                    matchedSymbols: matched.map(\.symbol),
                    portfolioWeightFraction: weight
                )
            )
        }

        return exposures.sorted { lhs, rhs in
            if abs(lhs.portfolioWeightFraction - rhs.portfolioWeightFraction) > 0.0001 {
                return lhs.portfolioWeightFraction > rhs.portfolioWeightFraction
            }
            return (lhs.theme.quote?.changePercent ?? 0) > (rhs.theme.quote?.changePercent ?? 0)
        }
    }

    func resolvedMemberSymbols(
        for theme: InvestmentTheme,
        detailsBySlug: [String: InvestmentThemeDetail]
    ) -> [String] {
        if let detail = detailsBySlug[theme.slug], !detail.members.isEmpty {
            return detail.members.map(\.symbol)
        }
        if !theme.previewSymbols.isEmpty {
            return theme.previewSymbols
        }
        return Self.fallbackSymbolsBySlug[theme.slug] ?? []
    }

    /// Price-only fallback shown until the server's news-grounded brief arrives.
    /// It states what the quotes show and never guesses a reason.
    func buildThemeBrief(
        detail: InvestmentThemeDetail,
        locale: Locale
    ) -> ThemeBriefSnapshot {
        let quote = detail.theme.quote
        let quotedMembers = detail.members
            .compactMap { member -> (ThemeMember, ThemeMemberQuote)? in
                guard let q = member.quote else { return nil }
                return (member, q)
            }
            .sorted { $0.1.changePercent > $1.1.changePercent }

        let mode = ThemeBriefMode.resolve(
            themeChangePercent: quote?.changePercent,
            memberChangePercents: quotedMembers.map(\.1.changePercent)
        )

        let headline: String
        if let quote, let leader = quotedMembers.first, let laggard = quotedMembers.last {
            let leaderText = "\(leader.0.symbol) \(AppFormatter.signedPercent(leader.1.changeFraction))"
            let laggardText = "\(laggard.0.symbol) \(AppFormatter.signedPercent(laggard.1.changeFraction))"
            switch mode {
            case .move where quote.decliners == 0 && quote.advancers > 0:
                headline = L10n.format("markets.intel.brief_all_up", locale: locale, "\(leaderText)")
            case .move where quote.advancers == 0 && quote.decliners > 0:
                headline = L10n.format("markets.intel.brief_all_down", locale: locale, "\(laggardText)")
            case .move:
                headline = L10n.format("markets.intel.brief_split", locale: locale, "\(leaderText)", "\(laggardText)")
            case .summary:
                headline = L10n.format("markets.intel.brief_quiet", locale: locale, "\(leaderText)")
            }
        } else {
            let desc = detail.theme.localizedDescription(locale: locale)
            headline = desc.isEmpty
                ? (L10n.string("markets.intel.brief_no_quotes", locale: locale))
                : desc
        }

        return ThemeBriefSnapshot(
            mode: mode,
            headline: headline,
            analysis: nil,
            watch: nil,
            sources: [],
            changePercent: quote?.changePercent,
            generatedAt: nil
        )
    }

    // MARK: - Private Helpers

    private static func composeEditorialSummary(
        overview: MarketOverview?,
        sortedThemes: [(InvestmentTheme, ThemeQuoteSummary)],
        risingCount: Int,
        totalCount: Int,
        locale: Locale
    ) -> String {

        if totalCount >= 2,
           let top1 = sortedThemes.first,
           let bottom1 = sortedThemes.last {
            let topName = top1.0.localizedName(locale: locale)
            let bottomName = bottom1.0.localizedName(locale: locale)
            let secondTopName = sortedThemes.count >= 3 ? sortedThemes[1].0.localizedName(locale: locale) : nil
            let ratio = Double(risingCount) / Double(totalCount)

            let toneKey = if ratio >= 0.65 {
                "markets.intel.tone_risk_on"
            } else if ratio <= 0.35 {
                "markets.intel.tone_risk_off"
            } else {
                "markets.intel.tone_mixed"
            }
            let tone = L10n.string(toneKey, locale: locale)

            if let secondTopName, top1.1.changePercent > 0, bottom1.1.changePercent < 0 {
                return L10n.format("markets.intel.summary_two_leaders", locale: locale, tone, topName, secondTopName, bottomName)
            }
            return L10n.format("markets.intel.summary_one_leader", locale: locale, tone, topName, bottomName)
        }

        if let overview, !overview.indexQuotes.isEmpty {
            let qqq = overview.indexQuotes.first(where: { $0.symbol == "QQQ" }) ?? overview.indexQuotes[0]
            let spy = overview.indexQuotes.first(where: { $0.symbol == "SPY" })
            let qqqPct = AppFormatter.signedPercent(qqq.percentChange)
            if let spy, spy.symbol != qqq.symbol {
                let spyPct = AppFormatter.signedPercent(spy.percentChange)
                return L10n.format("markets.intel.summary_two_indices", locale: locale, "\(spy.symbol)", "\(spyPct)", "\(qqq.symbol)", "\(qqqPct)")
            }
            return L10n.format("markets.intel.summary_one_index", locale: locale, "\(qqq.symbol)", "\(qqqPct)")
        }

        return L10n.string("markets.intel.summary_loading", locale: locale)
    }
}
