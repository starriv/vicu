import Foundation

protocol VicuMarketIntelligenceServicing: Sendable {
    func fetchMarketPulse() async throws -> CloudMarketPulse?
    func fetchThemeBrief(slug: String) async throws -> CloudThemeBrief?
    func fetchStockInsight(symbol: String) async throws -> StockInsightFetch
    func fetchMarketTemperature() async throws -> CloudMarketTemperature?
}

/// Connect-JSON client for `vicu.app.v1.MarketIntelligenceService` (L2 shared AI pulse & theme briefs).
struct VicuMarketIntelligenceClient: VicuMarketIntelligenceServicing {
    let connect: VicuConnectTransport

    init(connect: VicuConnectTransport) {
        self.connect = connect
    }

    func fetchMarketPulse() async throws -> CloudMarketPulse? {
        let response: GetMarketPulseResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.MarketIntelligence.getMarketPulse,
            body: EmptyMarketIntelRequestDTO(),
            auth: .requiredAppSession
        )
        return response.pulse?.toDomain()
    }

    func fetchThemeBrief(slug: String) async throws -> CloudThemeBrief? {
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        let response: GetThemeBriefResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.MarketIntelligence.getThemeBrief,
            body: GetThemeBriefRequestDTO(slug: normalized),
            auth: .requiredAppSession
        )
        return response.brief?.toDomain()
    }

    func fetchStockInsight(symbol: String) async throws -> StockInsightFetch {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return .unavailable }
        let response: GetStockInsightResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.MarketIntelligence.getStockInsight,
            body: GetStockInsightRequestDTO(symbol: normalized),
            auth: .requiredAppSession
        )
        return response.toDomain(fallbackSymbol: normalized)
    }
}

extension VicuMarketIntelligenceClient {
    func fetchMarketTemperature() async throws -> CloudMarketTemperature? {
        let response: GetMarketTemperatureResponseDTO = try await connect.post(
            path: APIPaths.VicuServer.MarketIntelligence.getMarketTemperature,
            body: EmptyMarketIntelRequestDTO(),
            auth: .requiredAppSession
        )
        return response.toDomain()
    }
}

struct NoopVicuMarketIntelligenceClient: VicuMarketIntelligenceServicing {
    func fetchMarketTemperature() async throws -> CloudMarketTemperature? { nil }
    func fetchMarketPulse() async throws -> CloudMarketPulse? { nil }
    func fetchThemeBrief(slug: String) async throws -> CloudThemeBrief? { nil }
    func fetchStockInsight(symbol: String) async throws -> StockInsightFetch { .unavailable }
}

// MARK: - Connect-JSON DTOs

private struct EmptyMarketIntelRequestDTO: Encodable, Sendable {}

private struct GetThemeBriefRequestDTO: Encodable, Sendable {
    let slug: String
}

struct GetMarketPulseResponseDTO: Decodable, Sendable {
    let pulse: CloudMarketPulseDTO?

    enum CodingKeys: String, CodingKey {
        case pulse
    }
}

struct CloudMarketPulseDTO: Decodable, Sendable {
    let sessionDateIso: String?
    let risingThemes: Int
    let totalThemes: Int
    let summaryEn: String
    let summaryZh: String
    let leadingSlug: String
    let laggingSlug: String
    let suggestedPromptsEn: [String]
    let suggestedPromptsZh: [String]
    let generatedAt: String?
    let slot: String?
    let headlineEn: String?
    let headlineZh: String?
    let points: [MarketPulsePointDTO]
    let indices: [MarketPulseIndexDTO]
    let inflows: [MarketPulseThemeFlowDTO]
    let outflows: [MarketPulseThemeFlowDTO]
    let leaders: [MarketPulseThemeNoteDTO]
    let laggards: [MarketPulseThemeNoteDTO]
    let news: [MarketPulseNewsDTO]
    let watchEn: [String]
    let watchZh: [String]

    enum CodingKeys: String, CodingKey {
        case slot, headlineEn, headlineZh, points, indices, inflows, outflows, leaders, laggards, news, watchEn, watchZh
        case sessionDateIso
        case risingThemes
        case totalThemes
        case summaryEn
        case summaryZh
        case leadingSlug
        case laggingSlug
        case suggestedPromptsEn
        case suggestedPromptsZh
        case generatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionDateIso = VicuProtoJSON.nonEmptyString(try? c.decode(String.self, forKey: .sessionDateIso))
        self.risingThemes = (try? c.decode(Int.self, forKey: .risingThemes)) ?? 0
        self.totalThemes = (try? c.decode(Int.self, forKey: .totalThemes)) ?? 0
        self.summaryEn = (try? c.decode(String.self, forKey: .summaryEn)) ?? ""
        self.summaryZh = (try? c.decode(String.self, forKey: .summaryZh)) ?? ""
        self.leadingSlug = (try? c.decode(String.self, forKey: .leadingSlug)) ?? ""
        self.laggingSlug = (try? c.decode(String.self, forKey: .laggingSlug)) ?? ""
        self.suggestedPromptsEn = (try? c.decode([String].self, forKey: .suggestedPromptsEn)) ?? []
        self.suggestedPromptsZh = (try? c.decode([String].self, forKey: .suggestedPromptsZh)) ?? []
        self.generatedAt = try? c.decode(String.self, forKey: .generatedAt)
        self.slot = try? c.decode(String.self, forKey: .slot)
        self.headlineEn = try? c.decode(String.self, forKey: .headlineEn)
        self.headlineZh = try? c.decode(String.self, forKey: .headlineZh)
        self.points = (try? c.decode([MarketPulsePointDTO].self, forKey: .points)) ?? []
        self.indices = (try? c.decode([MarketPulseIndexDTO].self, forKey: .indices)) ?? []
        self.inflows = (try? c.decode([MarketPulseThemeFlowDTO].self, forKey: .inflows)) ?? []
        self.outflows = (try? c.decode([MarketPulseThemeFlowDTO].self, forKey: .outflows)) ?? []
        self.leaders = (try? c.decode([MarketPulseThemeNoteDTO].self, forKey: .leaders)) ?? []
        self.laggards = (try? c.decode([MarketPulseThemeNoteDTO].self, forKey: .laggards)) ?? []
        self.news = (try? c.decode([MarketPulseNewsDTO].self, forKey: .news)) ?? []
        self.watchEn = (try? c.decode([String].self, forKey: .watchEn)) ?? []
        self.watchZh = (try? c.decode([String].self, forKey: .watchZh)) ?? []
    }

    func toDomain() -> CloudMarketPulse {
        let resolvedSlot: ThemeBriefSlot? = switch slot {
        case "THEME_BRIEF_SLOT_PRE_MARKET": .preMarket
        case "THEME_BRIEF_SLOT_INTRADAY": .intraday
        case "THEME_BRIEF_SLOT_POST_MARKET": .postMarket
        default: nil
        }
        return CloudMarketPulse(
            sessionDateISO: sessionDateIso,
            risingThemes: risingThemes,
            totalThemes: totalThemes,
            summaryEn: summaryEn,
            summaryZh: summaryZh,
            leadingSlug: leadingSlug,
            laggingSlug: laggingSlug,
            suggestedPromptsEn: suggestedPromptsEn,
            suggestedPromptsZh: suggestedPromptsZh,
            generatedAt: VicuProtoJSON.parseTimestamp(generatedAt),
            slot: resolvedSlot,
            points: points.compactMap { $0.toDomain() },
            indices: indices.compactMap { $0.toDomain() },
            inflows: inflows.compactMap { $0.toDomain() },
            outflows: outflows.compactMap { $0.toDomain() },
            leaders: leaders.compactMap { $0.toDomain() },
            laggards: laggards.compactMap { $0.toDomain() },
            news: news.compactMap { $0.toDomain() },
            watchEn: watchEn,
            watchZh: watchZh
        )
    }
}

struct MarketPulsePointDTO: Decodable, Sendable {
    let tag: String?
    let textEn: String?
    let textZh: String?

    /// Nil for a tag this app version does not know or a point without text.
    func toDomain() -> MarketPulsePoint? {
        let resolved: MarketPulsePoint.Tag? = switch tag {
        case "MARKET_PULSE_POINT_TAG_INDEX": .index
        case "MARKET_PULSE_POINT_TAG_FLOW": .flow
        case "MARKET_PULSE_POINT_TAG_THEMES": .themes
        case "MARKET_PULSE_POINT_TAG_NEWS": .news
        case "MARKET_PULSE_POINT_TAG_EVENT": .event
        default: nil
        }
        let hasEn = !(textEn ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasZh = !(textZh ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard let resolved, hasEn || hasZh else { return nil }
        return MarketPulsePoint(tag: resolved, textEn: textEn ?? "", textZh: textZh ?? "")
    }
}

struct MarketPulseIndexDTO: Decodable, Sendable {
    let symbol: String?
    let changePercent: Double?
    let vsMa20Percent: Double?
    let netInflow: Double?
    let largeNetInflow: Double?

    func toDomain() -> MarketPulseIndex? {
        guard let symbol, !symbol.isEmpty else { return nil }
        return MarketPulseIndex(
            symbol: symbol,
            changePercent: changePercent,
            vsMA20Percent: vsMa20Percent,
            netInflow: netInflow,
            largeNetInflow: largeNetInflow
        )
    }
}

struct MarketPulseThemeFlowDTO: Decodable, Sendable {
    let slug: String?
    let netInflow: Double?

    func toDomain() -> MarketPulseThemeFlow? {
        guard let slug, !slug.isEmpty else { return nil }
        return MarketPulseThemeFlow(slug: slug, netInflow: netInflow ?? 0)
    }
}

struct MarketPulseThemeNoteDTO: Decodable, Sendable {
    let slug: String?
    let changePercent: Double?
    let reasonEn: String?
    let reasonZh: String?

    func toDomain() -> MarketPulseThemeNote? {
        guard let slug, !slug.isEmpty else { return nil }
        return MarketPulseThemeNote(slug: slug, changePercent: changePercent ?? 0, reasonEn: reasonEn ?? "", reasonZh: reasonZh ?? "")
    }
}

struct MarketPulseNewsDTO: Decodable, Sendable {
    let source: CloudThemeBriefSourceDTO?
    let whyEn: String?
    let whyZh: String?

    func toDomain() -> MarketPulseNews? {
        guard let source = source?.toDomain() else { return nil }
        return MarketPulseNews(source: source, whyEn: whyEn ?? "", whyZh: whyZh ?? "")
    }
}

struct GetThemeBriefResponseDTO: Decodable, Sendable {
    let brief: CloudThemeBriefDTO?

    enum CodingKeys: String, CodingKey {
        case brief
    }
}

struct CloudThemeBriefDTO: Decodable, Sendable {
    let slug: String
    let sessionDateIso: String?
    let driverEn: String
    let driverZh: String
    let breadthEn: String
    let breadthZh: String
    let riskEn: String
    let riskZh: String
    let generatedAt: String?
    let mode: String?
    let changePercent: Double?
    let sources: [CloudThemeBriefSourceDTO]
    let slot: String?
    let nextUpdateAt: String?
    let pointsEn: [String]
    let pointsZh: [String]

    enum CodingKeys: String, CodingKey {
        case pointsEn
        case pointsZh
        case slot
        case nextUpdateAt
        case mode
        case changePercent
        case sources
        case slug
        case sessionDateIso
        case driverEn
        case driverZh
        case breadthEn
        case breadthZh
        case riskEn
        case riskZh
        case generatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.slug = (try? c.decode(String.self, forKey: .slug)) ?? ""
        self.sessionDateIso = VicuProtoJSON.nonEmptyString(try? c.decode(String.self, forKey: .sessionDateIso))
        self.driverEn = (try? c.decode(String.self, forKey: .driverEn)) ?? ""
        self.driverZh = (try? c.decode(String.self, forKey: .driverZh)) ?? ""
        self.breadthEn = (try? c.decode(String.self, forKey: .breadthEn)) ?? ""
        self.breadthZh = (try? c.decode(String.self, forKey: .breadthZh)) ?? ""
        self.riskEn = (try? c.decode(String.self, forKey: .riskEn)) ?? ""
        self.riskZh = (try? c.decode(String.self, forKey: .riskZh)) ?? ""
        self.generatedAt = try? c.decode(String.self, forKey: .generatedAt)
        self.mode = try? c.decode(String.self, forKey: .mode)
        self.changePercent = try? c.decode(Double.self, forKey: .changePercent)
        self.sources = (try? c.decode([CloudThemeBriefSourceDTO].self, forKey: .sources)) ?? []
        self.slot = try? c.decode(String.self, forKey: .slot)
        self.nextUpdateAt = try? c.decode(String.self, forKey: .nextUpdateAt)
        self.pointsEn = (try? c.decode([String].self, forKey: .pointsEn)) ?? []
        self.pointsZh = (try? c.decode([String].self, forKey: .pointsZh)) ?? []
    }

    func toDomain() -> CloudThemeBrief {
        let resolvedMode: ThemeBriefMode? = switch mode {
        case "THEME_BRIEF_MODE_MOVE": .move
        case "THEME_BRIEF_MODE_SUMMARY": .summary
        default: nil
        }
        let resolvedSlot: ThemeBriefSlot? = switch slot {
        case "THEME_BRIEF_SLOT_PRE_MARKET": .preMarket
        case "THEME_BRIEF_SLOT_INTRADAY": .intraday
        case "THEME_BRIEF_SLOT_POST_MARKET": .postMarket
        default: nil
        }
        return CloudThemeBrief(
            slug: slug,
            sessionDateISO: sessionDateIso,
            driverEn: driverEn,
            driverZh: driverZh,
            breadthEn: breadthEn,
            breadthZh: breadthZh,
            riskEn: riskEn,
            riskZh: riskZh,
            generatedAt: VicuProtoJSON.parseTimestamp(generatedAt),
            mode: resolvedMode,
            changePercent: changePercent,
            sources: sources.compactMap { $0.toDomain() },
            slot: resolvedSlot,
            pointsEn: pointsEn,
            pointsZh: pointsZh,
            nextUpdateAt: VicuProtoJSON.parseTimestamp(nextUpdateAt)
        )
    }
}

struct CloudThemeBriefSourceDTO: Decodable, Sendable {
    let headline: String?
    let source: String?
    let url: String?
    let symbols: [String]?
    let publishedAt: String?

    func toDomain() -> ThemeBriefSource? {
        guard let headline = VicuProtoJSON.nonEmptyString(headline?.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return ThemeBriefSource(
            headline: headline,
            source: source ?? "",
            url: url.flatMap { URL(string: $0) }.flatMap { ["https", "http"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil },
            symbols: symbols ?? [],
            publishedAt: VicuProtoJSON.parseTimestamp(publishedAt)
        )
    }
}

// MARK: - Stock insight

private struct GetStockInsightRequestDTO: Encodable, Sendable {
    let symbol: String
}

struct GetStockInsightResponseDTO: Decodable, Sendable {
    let state: String?
    let insight: CloudStockInsightDTO?
    let refreshing: Bool?

    enum CodingKeys: String, CodingKey {
        case state
        case insight
        case refreshing
    }

    init(state: String? = nil, insight: CloudStockInsightDTO? = nil, refreshing: Bool? = nil) {
        self.state = state
        self.insight = insight
        self.refreshing = refreshing
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.state = try? c.decode(String.self, forKey: .state)
        self.insight = try? c.decode(CloudStockInsightDTO.self, forKey: .insight)
        self.refreshing = try? c.decode(Bool.self, forKey: .refreshing)
    }

    func toDomain(fallbackSymbol: String? = nil) -> StockInsightFetch {
        switch state {
        case "STOCK_INSIGHT_STATE_READY":
            guard let insight = insight?.toDomain(fallbackSymbol: fallbackSymbol) else { return .unavailable }
            return .ready(insight, refreshing: refreshing ?? false)
        case "STOCK_INSIGHT_STATE_PENDING":
            return .pending
        default:
            return .unavailable
        }
    }
}

struct CloudStockInsightDTO: Decodable, Sendable {
    let symbol: String?
    let sessionDateIso: String?
    let slot: String?
    let headlineEn: String?
    let headlineZh: String?
    let driversEn: String?
    let driversZh: String?
    let valuationEn: String?
    let valuationZh: String?
    let levelsEn: String?
    let levelsZh: String?
    let metrics: StockInsightMetricsDTO?
    let sources: [CloudThemeBriefSourceDTO]?
    let generatedAt: String?

    enum CodingKeys: String, CodingKey {
        case symbol
        case sessionDateIso
        case slot
        case headlineEn
        case headlineZh
        case driversEn
        case driversZh
        case valuationEn
        case valuationZh
        case levelsEn
        case levelsZh
        case metrics
        case sources
        case generatedAt
    }

    init(
        symbol: String?,
        sessionDateIso: String?,
        slot: String?,
        headlineEn: String?,
        headlineZh: String?,
        driversEn: String?,
        driversZh: String?,
        valuationEn: String?,
        valuationZh: String?,
        levelsEn: String?,
        levelsZh: String?,
        metrics: StockInsightMetricsDTO?,
        sources: [CloudThemeBriefSourceDTO]?,
        generatedAt: String?
    ) {
        self.symbol = symbol
        self.sessionDateIso = sessionDateIso
        self.slot = slot
        self.headlineEn = headlineEn
        self.headlineZh = headlineZh
        self.driversEn = driversEn
        self.driversZh = driversZh
        self.valuationEn = valuationEn
        self.valuationZh = valuationZh
        self.levelsEn = levelsEn
        self.levelsZh = levelsZh
        self.metrics = metrics
        self.sources = sources
        self.generatedAt = generatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.symbol = try? c.decode(String.self, forKey: .symbol)
        self.sessionDateIso = try? c.decode(String.self, forKey: .sessionDateIso)
        self.slot = try? c.decode(String.self, forKey: .slot)
        self.headlineEn = try? c.decode(String.self, forKey: .headlineEn)
        self.headlineZh = try? c.decode(String.self, forKey: .headlineZh)
        self.driversEn = try? c.decode(String.self, forKey: .driversEn)
        self.driversZh = try? c.decode(String.self, forKey: .driversZh)
        self.valuationEn = try? c.decode(String.self, forKey: .valuationEn)
        self.valuationZh = try? c.decode(String.self, forKey: .valuationZh)
        self.levelsEn = try? c.decode(String.self, forKey: .levelsEn)
        self.levelsZh = try? c.decode(String.self, forKey: .levelsZh)
        self.metrics = try? c.decode(StockInsightMetricsDTO.self, forKey: .metrics)
        self.sources = try? c.decode([CloudThemeBriefSourceDTO].self, forKey: .sources)
        self.generatedAt = try? c.decode(String.self, forKey: .generatedAt)
    }

    /// Nil when the server sent no headline in either language: there is
    /// nothing to show without one.
    func toDomain(fallbackSymbol: String? = nil) -> CloudStockInsight? {
        let trimmedEn = (headlineEn ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedZh = (headlineZh ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEn.isEmpty || !trimmedZh.isEmpty else { return nil }
        let resolvedSlot: ThemeBriefSlot? = switch slot {
        case "THEME_BRIEF_SLOT_PRE_MARKET": .preMarket
        case "THEME_BRIEF_SLOT_INTRADAY": .intraday
        case "THEME_BRIEF_SLOT_POST_MARKET": .postMarket
        default: nil
        }
        let resolvedSymbol = (VicuProtoJSON.nonEmptyString(symbol) ?? VicuProtoJSON.nonEmptyString(fallbackSymbol) ?? "").uppercased()
        return CloudStockInsight(
            symbol: resolvedSymbol,
            sessionDateISO: VicuProtoJSON.nonEmptyString(sessionDateIso),
            slot: resolvedSlot,
            headlineEn: trimmedEn,
            headlineZh: trimmedZh,
            driversEn: driversEn ?? "",
            driversZh: driversZh ?? "",
            valuationEn: valuationEn ?? "",
            valuationZh: valuationZh ?? "",
            levelsEn: levelsEn ?? "",
            levelsZh: levelsZh ?? "",
            metrics: metrics?.toDomain() ?? StockInsightMetrics(),
            sources: (sources ?? []).compactMap { $0.toDomain() },
            generatedAt: VicuProtoJSON.parseTimestamp(generatedAt)
        )
    }
}

struct StockInsightMetricsDTO: Decodable, Sendable {
    let price: Double?
    let changePercent: Double?
    let ma20: Double?
    let ma50: Double?
    let high20d: Double?
    let low20d: Double?
    let high60d: Double?
    let low60d: Double?
    let change5dPercent: Double?
    let change10dPercent: Double?
    let change30dPercent: Double?
    let changeHalfYearPercent: Double?
    let changeYtdPercent: Double?
    let upDownVolumeRatio: Double?
    let marketCap: Double?
    let peTtm: Double?
    let pb: Double?
    let dividendYieldPercent: Double?
    let turnoverRatePercent: Double?
    let volumeRatio: Double?
    let netInflow: Double?
    let largeNetInflow: Double?

    enum CodingKeys: String, CodingKey {
        case price
        case changePercent
        case ma20
        case ma50
        case high20d
        case low20d
        case high60d
        case low60d
        case change5dPercent
        case change10dPercent
        case change30dPercent
        case changeHalfYearPercent
        case changeYtdPercent
        case upDownVolumeRatio
        case marketCap
        case peTtm
        case pb
        case dividendYieldPercent
        case turnoverRatePercent
        case volumeRatio
        case netInflow
        case largeNetInflow
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.price = c.decodeProtoDoubleIfPresent(forKey: .price)
        self.changePercent = c.decodeProtoDoubleIfPresent(forKey: .changePercent)
        self.ma20 = c.decodeProtoDoubleIfPresent(forKey: .ma20)
        self.ma50 = c.decodeProtoDoubleIfPresent(forKey: .ma50)
        self.high20d = c.decodeProtoDoubleIfPresent(forKey: .high20d)
        self.low20d = c.decodeProtoDoubleIfPresent(forKey: .low20d)
        self.high60d = c.decodeProtoDoubleIfPresent(forKey: .high60d)
        self.low60d = c.decodeProtoDoubleIfPresent(forKey: .low60d)
        self.change5dPercent = c.decodeProtoDoubleIfPresent(forKey: .change5dPercent)
        self.change10dPercent = c.decodeProtoDoubleIfPresent(forKey: .change10dPercent)
        self.change30dPercent = c.decodeProtoDoubleIfPresent(forKey: .change30dPercent)
        self.changeHalfYearPercent = c.decodeProtoDoubleIfPresent(forKey: .changeHalfYearPercent)
        self.changeYtdPercent = c.decodeProtoDoubleIfPresent(forKey: .changeYtdPercent)
        self.upDownVolumeRatio = c.decodeProtoDoubleIfPresent(forKey: .upDownVolumeRatio)
        self.marketCap = c.decodeProtoDoubleIfPresent(forKey: .marketCap)
        self.peTtm = c.decodeProtoDoubleIfPresent(forKey: .peTtm)
        self.pb = c.decodeProtoDoubleIfPresent(forKey: .pb)
        self.dividendYieldPercent = c.decodeProtoDoubleIfPresent(forKey: .dividendYieldPercent)
        self.turnoverRatePercent = c.decodeProtoDoubleIfPresent(forKey: .turnoverRatePercent)
        self.volumeRatio = c.decodeProtoDoubleIfPresent(forKey: .volumeRatio)
        self.netInflow = c.decodeProtoDoubleIfPresent(forKey: .netInflow)
        self.largeNetInflow = c.decodeProtoDoubleIfPresent(forKey: .largeNetInflow)
    }

    func toDomain() -> StockInsightMetrics {
        StockInsightMetrics(
            price: price,
            changePercent: changePercent,
            ma20: ma20,
            ma50: ma50,
            high20d: high20d,
            low20d: low20d,
            high60d: high60d,
            low60d: low60d,
            change5dPercent: change5dPercent,
            change10dPercent: change10dPercent,
            change30dPercent: change30dPercent,
            changeHalfYearPercent: changeHalfYearPercent,
            changeYtdPercent: changeYtdPercent,
            upDownVolumeRatio: upDownVolumeRatio,
            marketCap: marketCap,
            peTtm: peTtm,
            pb: pb,
            dividendYieldPercent: dividendYieldPercent,
            turnoverRatePercent: turnoverRatePercent,
            volumeRatio: volumeRatio,
            netInflow: netInflow,
            largeNetInflow: largeNetInflow
        )
    }
}

// MARK: - Market temperature DTOs

/// `GetMarketTemperatureResponse`. Proto3 JSON leaves out zero values, so every
/// field decodes leniently and a missing number is zero.
struct GetMarketTemperatureResponseDTO: Decodable, Sendable {
    let temperature: MarketTemperatureDTO?
    let history: [MarketTemperaturePointDTO]

    enum CodingKeys: String, CodingKey {
        case temperature, history
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.temperature = try? c.decode(MarketTemperatureDTO.self, forKey: .temperature)
        self.history = (try? c.decode([MarketTemperaturePointDTO].self, forKey: .history)) ?? []
    }

    func toDomain() -> CloudMarketTemperature? {
        guard let temperature else { return nil }
        let score = min(max(temperature.score, 0), 100)
        let level: MarketTemperatureLevel = switch temperature.level {
        case "MARKET_TEMPERATURE_LEVEL_FREEZING": .freezing
        case "MARKET_TEMPERATURE_LEVEL_COLD": .cold
        case "MARKET_TEMPERATURE_LEVEL_MILD": .mild
        case "MARKET_TEMPERATURE_LEVEL_WARM": .warm
        case "MARKET_TEMPERATURE_LEVEL_HOT": .hot
        default: MarketTemperatureLevel(score: score)
        }
        let slot: ThemeBriefSlot? = switch temperature.slot {
        case "THEME_BRIEF_SLOT_PRE_MARKET": .preMarket
        case "THEME_BRIEF_SLOT_INTRADAY": .intraday
        case "THEME_BRIEF_SLOT_POST_MARKET": .postMarket
        default: nil
        }
        var seenKinds: Set<MarketTemperatureKind> = []
        let components = temperature.components
            .compactMap { $0.toDomain() }
            .filter { seenKinds.insert($0.kind).inserted }

        var historyByDate: [String: MarketTemperaturePoint] = [:]
        for point in history {
            guard let date = VicuProtoJSON.nonEmptyString(point.dateIso) else { continue }
            historyByDate[date] = MarketTemperaturePoint(dateISO: date, score: min(max(point.score, 0), 100))
        }
        let sortedHistory = historyByDate.values.sorted { $0.dateISO < $1.dateISO }

        return CloudMarketTemperature(
            sessionDateISO: VicuProtoJSON.nonEmptyString(temperature.sessionDateIso),
            score: score,
            level: level,
            previousScore: temperature.previousScore.map { min(max($0, 0), 100) },
            // A kind this build does not know is skipped, as the API asks.
            components: components,
            readingEn: temperature.readingEn,
            readingZh: temperature.readingZh,
            slot: slot,
            generatedAt: VicuProtoJSON.parseTimestamp(temperature.generatedAt),
            history: sortedHistory
        )
    }
}

struct MarketTemperatureDTO: Decodable, Sendable {
    let sessionDateIso: String?
    let score: Int
    let level: String?
    let previousScore: Int?
    let components: [MarketTemperatureComponentDTO]
    let readingEn: String
    let readingZh: String
    let slot: String?
    let generatedAt: String?

    enum CodingKeys: String, CodingKey {
        case sessionDateIso, score, level, previousScore, components, readingEn, readingZh, slot, generatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionDateIso = try? c.decode(String.self, forKey: .sessionDateIso)
        self.score = (try? c.decode(Int.self, forKey: .score)) ?? 0
        self.level = try? c.decode(String.self, forKey: .level)
        self.previousScore = try? c.decode(Int.self, forKey: .previousScore)
        self.components = (try? c.decode([MarketTemperatureComponentDTO].self, forKey: .components)) ?? []
        self.readingEn = (try? c.decode(String.self, forKey: .readingEn)) ?? ""
        self.readingZh = (try? c.decode(String.self, forKey: .readingZh)) ?? ""
        self.slot = try? c.decode(String.self, forKey: .slot)
        self.generatedAt = try? c.decode(String.self, forKey: .generatedAt)
    }
}

struct MarketTemperatureComponentDTO: Decodable, Sendable {
    let kind: String?
    let score: Int
    let value: Double?
    let fearSource: String?

    enum CodingKeys: String, CodingKey {
        case kind, score, value, fearSource
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try? c.decode(String.self, forKey: .kind)
        self.score = (try? c.decode(Int.self, forKey: .score)) ?? 0
        self.value = c.decodeProtoDoubleIfPresent(forKey: .value)
        self.fearSource = try? c.decode(String.self, forKey: .fearSource)
    }

    func toDomain() -> MarketTemperatureComponent? {
        let resolved: MarketTemperatureKind? = switch kind {
        case "MARKET_TEMPERATURE_KIND_FEAR": .fear
        case "MARKET_TEMPERATURE_KIND_TREND": .trend
        case "MARKET_TEMPERATURE_KIND_BREADTH": .breadth
        case "MARKET_TEMPERATURE_KIND_FLOW": .flow
        case "MARKET_TEMPERATURE_KIND_OPTIONS": .options
        case "MARKET_TEMPERATURE_KIND_HAVEN": .haven
        default: nil
        }
        guard let resolved else { return nil }
        return MarketTemperatureComponent(
            kind: resolved,
            score: min(max(score, 0), 100),
            value: value,
            usesRealizedVolatility: fearSource == "MARKET_TEMPERATURE_FEAR_SOURCE_REALIZED_VOL"
        )
    }
}

struct MarketTemperaturePointDTO: Decodable, Sendable {
    let dateIso: String?
    let score: Int

    enum CodingKeys: String, CodingKey {
        case dateIso, score
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dateIso = try? c.decode(String.self, forKey: .dateIso)
        self.score = (try? c.decode(Int.self, forKey: .score)) ?? 0
    }
}
