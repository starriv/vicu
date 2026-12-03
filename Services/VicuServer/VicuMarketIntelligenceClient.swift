import Foundation

protocol VicuMarketIntelligenceServicing: Sendable {
    func fetchMarketPulse() async throws -> CloudMarketPulse?
    func fetchThemeBrief(slug: String) async throws -> CloudThemeBrief?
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
}

struct NoopVicuMarketIntelligenceClient: VicuMarketIntelligenceServicing {
    func fetchMarketPulse() async throws -> CloudMarketPulse? { nil }
    func fetchThemeBrief(slug: String) async throws -> CloudThemeBrief? { nil }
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

    enum CodingKeys: String, CodingKey {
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
    }

    func toDomain() -> CloudMarketPulse {
        CloudMarketPulse(
            sessionDateISO: sessionDateIso,
            risingThemes: risingThemes,
            totalThemes: totalThemes,
            summaryEn: summaryEn,
            summaryZh: summaryZh,
            leadingSlug: leadingSlug,
            laggingSlug: laggingSlug,
            suggestedPromptsEn: suggestedPromptsEn,
            suggestedPromptsZh: suggestedPromptsZh,
            generatedAt: VicuProtoJSON.parseTimestamp(generatedAt)
        )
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
