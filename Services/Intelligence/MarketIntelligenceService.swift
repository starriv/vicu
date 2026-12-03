import Foundation

protocol MarketIntelligenceServicing: Sendable {
    func buildPulse(
        overview: MarketOverview?,
        themes: [InvestmentTheme],
        exposures: [PortfolioThemeExposure],
        locale: Locale
    ) -> MarketPulseSnapshot

    func computePortfolioExposures(
        positions: [AlpacaPosition],
        themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail]
    ) -> [PortfolioThemeExposure]

    func buildThemeBrief(
        detail: InvestmentThemeDetail,
        locale: Locale
    ) -> ThemeBriefSnapshot

    func respond(
        to query: String,
        overview: MarketOverview?,
        themes: [InvestmentTheme],
        focusedTheme: InvestmentThemeDetail?,
        exposures: [PortfolioThemeExposure],
        themeBriefs: [String: CloudThemeBrief],
        locale: Locale
    ) async -> MarketCopilotMessage

    /// The theme a Copilot question is about: the focused one, else one named in the query.
    func matchedTheme(
        in query: String,
        themes: [InvestmentTheme],
        focusedTheme: InvestmentThemeDetail?
    ) -> InvestmentTheme?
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
        positions: [AlpacaPosition],
        themes: [InvestmentTheme],
        detailsBySlug: [String: InvestmentThemeDetail]
    ) -> [PortfolioThemeExposure] {
        guard !positions.isEmpty, !themes.isEmpty else {
            return []
        }

        var valueBySymbol: [String: Double] = [:]
        var totalGrossValue = 0.0

        for position in positions where position.assetCategory != .option {
            let symbol = position.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !symbol.isEmpty else { continue }
            let absMV = abs(NumberParser.double(from: position.marketValue) ?? 0)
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

            var matched: [(symbol: String, value: Double)] = []
            for symbol in memberSymbols {
                if let value = valueBySymbol[symbol], value > 0 {
                    matched.append((symbol, value))
                }
            }
            guard !matched.isEmpty else { continue }

            matched.sort { $0.value > $1.value }
            let matchedTotal = matched.reduce(0.0) { $0 + $1.value }
            let weight = min(max(matchedTotal / totalGrossValue, 0), 1)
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
        let quote = detail.recomputedQuoteSummary()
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

    func matchedTheme(
        in query: String,
        themes: [InvestmentTheme],
        focusedTheme: InvestmentThemeDetail?
    ) -> InvestmentTheme? {
        if let focusedTheme {
            return focusedTheme.theme
        }
        let lower = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return themes.first { theme in
            lower.contains(theme.nameZh.lowercased()) && !theme.nameZh.isEmpty
                || lower.contains(theme.name.lowercased())
                || lower.contains(theme.slug.lowercased())
        }
    }

    func respond(
        to query: String,
        overview: MarketOverview?,
        themes: [InvestmentTheme],
        focusedTheme: InvestmentThemeDetail?,
        exposures: [PortfolioThemeExposure],
        themeBriefs: [String: CloudThemeBrief] = [:],
        locale: Locale
    ) async -> MarketCopilotMessage {
        let lower = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. Portfolio exposure query
        if lower.contains("持仓") || lower.contains("仓位") || lower.contains("portfolio") || lower.contains("exposure") || lower.contains("holding") {
            if exposures.isEmpty {
                let text = L10n.string("markets.intel.reply_no_overlap", locale: locale)
                let actions = themes.prefix(2).map {
                    MarketCopilotAction(
                        title: $0.localizedName(locale: locale),
                        destination: .theme(slug: $0.slug)
                    )
                }
                return MarketCopilotMessage(role: .assistant, text: text, actions: actions)
            }

            let topExposures = Array(exposures.prefix(3))
            let lines = topExposures.map { exp -> String in
                let weightText = AppFormatter.percent(exp.portfolioWeightFraction)
                let changeText = exp.theme.quote.map { AppFormatter.signedPercent($0.changeFraction) } ?? AppFormatter.placeholder
                let symbolsText = exp.matchedSymbols.prefix(3).joined(separator: " · ")
                return L10n.format("markets.intel.reply_exposure_line", locale: locale, "\(exp.theme.localizedName(locale: locale))", "\(weightText)", "\(changeText)", "\(symbolsText)")
            }.joined(separator: "\n")

            let intro = L10n.format("markets.intel.reply_exposure_intro", locale: locale, "\(topExposures.count)")
            let note = L10n.string("markets.intel.reply_exposure_note", locale: locale)
            let actions = topExposures.map {
                MarketCopilotAction(
                    title: L10n.format("markets.intel.action_open_theme", locale: locale, "\($0.theme.localizedName(locale: locale))"),
                    destination: .theme(slug: $0.theme.slug)
                )
            }
            return MarketCopilotMessage(
                role: .assistant,
                text: "\(intro)\n\(lines)\n\n\(note)",
                actions: actions
            )
        }

        // 2. Focused theme or theme mentioned in query
        if let theme = matchedTheme(in: query, themes: themes, focusedTheme: focusedTheme) {
            let title = theme.localizedName(locale: locale)
            let quote = (focusedTheme?.theme.slug == theme.slug ? focusedTheme?.recomputedQuoteSummary() : nil) ?? theme.quote
            let changeText = quote.map { AppFormatter.signedPercent($0.changeFraction) } ?? AppFormatter.placeholder
            var parts: [String] = []
            if let quote {
                parts.append(
                    L10n.format("markets.intel.reply_theme_change", locale: locale, "\(title)", "\(changeText)", "\(quote.advancers)", "\(quote.decliners)", "\(quote.memberCount)")
                )
            } else {
                parts.append(
                    L10n.format("markets.intel.reply_theme_members", locale: locale, "\(title)", "\(theme.memberCount)")
                )
            }

            // The server brief is written from live news; prefer it over anything derived from prices.
            let brief = themeBriefs[theme.slug].flatMap { cloud -> ThemeBriefSnapshot? in
                if let briefDate = cloud.sessionDateISO, let quoteDate = quote?.sessionDateISO, briefDate != quoteDate {
                    return nil
                }
                return cloud.toBriefSnapshot(locale: locale)
            }
            if let brief, let analysis = brief.analysis {
                parts.append(brief.headline)
                parts.append(analysis)
                if let watch = brief.watch {
                    parts.append(L10n.format("markets.intel.reply_watch", locale: locale, "\(watch)"))
                }
                if let source = brief.sources.first {
                    parts.append(L10n.format("markets.intel.reply_source", locale: locale, "\(source.headline)"))
                }
            } else {
                parts.append(
                    L10n.string("markets.intel.reply_no_news", locale: locale)
                )
            }

            if let detail = focusedTheme, detail.theme.slug == theme.slug {
                let sortedMembers = detail.members
                    .compactMap { m -> (ThemeMember, ThemeMemberQuote)? in
                        guard let q = m.quote else { return nil }
                        return (m, q)
                    }
                    .sorted { $0.1.changePercent > $1.1.changePercent }
                if let top = sortedMembers.first, let bottom = sortedMembers.last, top.0.symbol != bottom.0.symbol {
                    parts.append(
                        L10n.format("markets.intel.reply_best_worst", locale: locale, "\(top.0.symbol)", "\(AppFormatter.signedPercent(top.1.changeFraction))", "\(bottom.0.symbol)", "\(AppFormatter.signedPercent(bottom.1.changeFraction))")
                    )
                }
            }

            let desc = theme.localizedDescription(locale: locale)
            if !desc.isEmpty {
                parts.append(L10n.format("markets.intel.reply_scope", locale: locale, "\(desc)"))
            }

            var actions: [MarketCopilotAction] = []
            if focusedTheme?.theme.slug != theme.slug {
                actions.append(
                    MarketCopilotAction(
                        title: L10n.format("markets.intel.action_open_theme_detail", locale: locale, "\(title)"),
                        destination: .theme(slug: theme.slug)
                    )
                )
            }
            if let topMember = focusedTheme?.members.first {
                actions.append(
                    MarketCopilotAction(
                        title: L10n.format("markets.intel.action_open_symbol", locale: locale, "\(topMember.symbol)"),
                        destination: .asset(symbol: topMember.symbol)
                    )
                )
            }

            return MarketCopilotMessage(
                role: .assistant,
                text: parts.joined(separator: "\n\n"),
                actions: actions
            )
        }

        // 3. General market rotation & overview
        let quotedThemes = themes.compactMap { t -> (InvestmentTheme, ThemeQuoteSummary)? in
            guard let q = t.quote else { return nil }
            return (t, q)
        }.sorted { $0.1.changePercent > $1.1.changePercent }

        let indexLine: String
        if let overview, !overview.indexQuotes.isEmpty {
            let formatted = overview.indexQuotes.map { idx in
                "\(idx.symbol) \(AppFormatter.signedPercent(idx.percentChange))"
            }.joined(separator: " · ")
            indexLine = L10n.format("markets.intel.reply_index_proxies", locale: locale, "\(formatted)")
        } else {
            indexLine = ""
        }

        let leaders = Array(quotedThemes.prefix(2))
        let laggards = Array(quotedThemes.suffix(2).reversed())

        var paragraphs: [String] = []
        if !indexLine.isEmpty {
            paragraphs.append(indexLine)
        }
        if !leaders.isEmpty {
            let leaderText = leaders.map {
                "\($0.0.localizedName(locale: locale)) \(AppFormatter.signedPercent($0.1.changeFraction))"
            }.joined(separator: "、")
            paragraphs.append(
                L10n.format("markets.intel.reply_leading_themes", locale: locale, "\(leaderText)")
            )
        }
        if !laggards.isEmpty, laggards.first?.0.slug != leaders.first?.0.slug {
            let laggardText = laggards.map {
                "\($0.0.localizedName(locale: locale)) \(AppFormatter.signedPercent($0.1.changeFraction))"
            }.joined(separator: "、")
            paragraphs.append(
                L10n.format("markets.intel.reply_lagging_themes", locale: locale, "\(laggardText)")
            )
        }
        if paragraphs.isEmpty {
            paragraphs.append(
                L10n.string("markets.intel.reply_quotes_unavailable", locale: locale)
            )
        }

        var actions: [MarketCopilotAction] = []
        if let firstLeader = leaders.first {
            actions.append(
                MarketCopilotAction(
                    title: "\(firstLeader.0.localizedName(locale: locale)) \(AppFormatter.signedPercent(firstLeader.1.changeFraction))",
                    destination: .theme(slug: firstLeader.0.slug)
                )
            )
        }
        if let firstLaggard = laggards.first, firstLaggard.0.slug != leaders.first?.0.slug {
            actions.append(
                MarketCopilotAction(
                    title: "\(firstLaggard.0.localizedName(locale: locale)) \(AppFormatter.signedPercent(firstLaggard.1.changeFraction))",
                    destination: .theme(slug: firstLaggard.0.slug)
                )
            )
        }

        return MarketCopilotMessage(
            role: .assistant,
            text: paragraphs.joined(separator: "\n\n"),
            actions: actions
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
